-- AvatarEditorService, from fixtures. Nothing reaches Roblox's catalog or avatar
-- web services: the catalog is headless.catalog, each user's inventory, favorites,
-- head shapes and outfits come from fixtures, and prompts are answered by
-- headless.avatarPrompt and recorded in headless.avatarPrompts.
return function(host, env)
	local method, event, headless = host.method, host.event, env.headless
	local players = game:GetService("Players")
	local SERVICE = "AvatarEditorService"

	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for k, v in value do
			copy[k] = deepCopy(v)
		end
		return copy
	end
	local function named(value)
		return if typeof(value) == "EnumItem" then value.Name else value
	end
	-- The server's Player for a client's LocalPlayer, or nil on the server.
	local function sideOf(service)
		local dm = service:FindFirstAncestorOfClass("DataModel") or game
		if dm == game then
			return nil
		end
		local me = dm:GetService("Players").LocalPlayer
		return me and (host.original(me) or me)
	end
	local function localPlayer(service, name)
		local player = sideOf(service)
		if not player then
			error(`{name} can only be called from a LocalScript`, 3)
		end
		return player
	end
	local function enumArg(value, enum, name)
		if typeof(value) == "EnumItem" and value.EnumType == enum then
			return value
		end
		for _, item in enum:GetEnumItems() do
			if item.Name == value or item.Value == value then
				return item
			end
		end
		error(`Unable to cast {typeof(value)} to {name}`, 3)
	end
	local function idArg(value, name)
		if type(value) ~= "number" or value % 1 ~= 0 then
			error(`invalid argument to '{name}' (int64 expected, got {typeof(value)})`, 3)
		end
		return value
	end
	local function descriptionArg(value, name)
		if typeof(value) ~= "Instance" or not value:IsA("HumanoidDescription") then
			error(`invalid argument to '{name}' (HumanoidDescription expected, got {typeof(value)})`, 3)
		end
		return value
	end
	-- A web request: a frame's wait, then an error while
	-- headless.avatarEditorUnavailable is true.
	local function request(name)
		env.task.wait()
		if headless.avatarEditorUnavailable then
			error(`{name}: HTTP 503 (Service Unavailable)`, 3)
		end
	end
	-- Roblox's experience-wide limit of 100 requests a second to the catalog,
	-- recommendation and favorite endpoints, on the virtual clock.
	local recent = {}
	local function throttle(name)
		local now = host.clock()
		while recent[1] and recent[1] <= now - 1 do
			table.remove(recent, 1)
		end
		if #recent >= 100 then
			error(`{name}: HTTP 429 (Too Many Requests)`, 3)
		end
		table.insert(recent, now)
	end

	-- Pages hold a snapshot of their entries, a fixed number a page.
	local pageState = {}
	local function pages(class, entries, size)
		local p = Instance.new(class)
		p.IsFinished = #entries <= size
		pageState[p] = { entries = entries, first = 1, size = size }
		return p
	end
	host.pages = pages
	for _, class in { "CatalogPages", "InventoryPages", "OutfitPages", "RecommendationPages" } do
		method(class, "GetCurrentPage", function(p)
			local state, list = pageState[p], {}
			if state then
				for i = state.first, math.min(state.first + state.size - 1, #state.entries) do
					table.insert(list, deepCopy(state.entries[i]))
				end
			end
			return list
		end)
		method(class, "AdvanceToNextPageAsync", function(p)
			local state = pageState[p]
			if not state or state.first + state.size > #state.entries then
				error("No pages to advance to", 2)
			end
			env.task.wait()
			state.first += state.size
			p.IsFinished = state.first + state.size > #state.entries
		end)
	end

	-- GetAccessoryType: accessory asset types to the slot they occupy.
	local ACCESSORY_TYPES = {
		Hat = "Hat",
		HairAccessory = "Hair",
		FaceAccessory = "Face",
		NeckAccessory = "Neck",
		ShoulderAccessory = "Shoulder",
		FrontAccessory = "Front",
		BackAccessory = "Back",
		WaistAccessory = "Waist",
		TShirtAccessory = "TShirt",
		ShirtAccessory = "Shirt",
		PantsAccessory = "Pants",
		JacketAccessory = "Jacket",
		SweaterAccessory = "Sweater",
		ShortsAccessory = "Shorts",
		LeftShoeAccessory = "LeftShoe",
		RightShoeAccessory = "RightShoe",
		DressSkirtAccessory = "DressSkirt",
		EyebrowAccessory = "Eyebrow",
		EyelashAccessory = "Eyelash",
	}
	local LAYERED_ASSET_TYPES = {}
	for assetType, accessoryType in ACCESSORY_TYPES do
		LAYERED_ASSET_TYPES[accessoryType] = assetType
	end
	method(SERVICE, "GetAccessoryType", function(_, assetType)
		assetType = enumArg(assetType, Enum.AvatarAssetType, "AvatarAssetType")
		local slot = ACCESSORY_TYPES[assetType.Name]
		return if slot then Enum.AccessoryType[slot] else Enum.AccessoryType.Unknown
	end)

	-- The catalog is headless.catalog: a list of items in Roblox's Item Details
	-- Response format, each with an Id and an ItemType ("Asset", the default, or
	-- "Bundle"). Fixture-only fields: Recommended (item IDs to recommend for it),
	-- Categories (CatalogCategoryFilter names it appears under) and Created (an ISO
	-- date for the RecentlyCreated sort).
	local FIXTURE_ONLY = {
		Recommended = true,
		Categories = true,
		Created = true,
		Owned = true,
		IsPurchasable = true,
		ExpectedSellerId = true,
		CreatingUniverseId = true,
		CurrentVersionId = true,
	}
	local function kindOf(entry)
		return if named(entry.ItemType) == "Bundle" then "Bundle" else "Asset"
	end
	local function findItem(id, kind)
		for _, entry in headless.catalog or {} do
			if tonumber(entry.Id) == id and kindOf(entry) == kind then
				return entry
			end
		end
		return nil
	end
	-- Whether a user owns an item: assets in their inventory fixture or bought this
	-- session, bundles bought this session.
	local function owned(userId, kind, id)
		if not userId then
			return false
		end
		if kind == "Bundle" then
			return ((headless.ownedBundles or {})[userId] or {})[id] == true
		end
		if ((headless.ownedAssets or {})[userId] or {})[id] == true then
			return true
		end
		for _, item in (headless.inventories or {})[userId] or {} do
			if tonumber(item.AssetId) == id then
				return true
			end
		end
		return false
	end
	local DEFAULTS = {
		Name = "",
		Description = "",
		ProductId = 0,
		Price = 0,
		CreatorType = "User",
		CreatorTargetId = 0,
		CreatorName = "",
		CreatorHasVerifiedBadge = false,
		FavoriteCount = 0,
		PurchaseCount = 0,
	}
	local function details(entry, userId)
		local out = {}
		for key, value in entry do
			if not FIXTURE_ONLY[key] then
				out[key] = deepCopy(named(value))
			end
		end
		for key, value in DEFAULTS do
			if out[key] == nil then
				out[key] = value
			end
		end
		out.Id = tonumber(entry.Id)
		out.ItemType = kindOf(entry)
		out.ItemStatus = out.ItemStatus or {}
		out.ItemRestrictions = out.ItemRestrictions or {}
		if out.ItemType == "Bundle" then
			out.AssetType = nil
			out.BundledItems = out.BundledItems or {}
			for _, item in out.BundledItems do
				item.AssetType = named(item.AssetType)
				item.Type = item.Type or "Asset"
				item.Owned = owned(userId, if item.Type == "Bundle" then "Bundle" else "Asset", tonumber(item.Id))
			end
		else
			out.BundleType, out.BundledItems = nil, nil
		end
		return out
	end
	local function userOf(service)
		local player = sideOf(service)
		return player and player.UserId
	end
	local function itemDetails(service, itemId, itemType, name)
		local id = idArg(itemId, name)
		local kind = enumArg(itemType, Enum.AvatarItemType, "AvatarItemType").Name
		throttle(name)
		request(name)
		local entry = findItem(id, kind)
		if not entry then
			error(`{name} failed: no {kind} {id} in headless.catalog`, 3)
		end
		local userId = userOf(service)
		local out = details(entry, userId)
		local own = owned(userId, kind, id)
		out.Owned = own
		if entry.IsPurchasable ~= nil then
			out.IsPurchasable = entry.IsPurchasable
		else
			out.IsPurchasable = not own and out.PriceStatus ~= "Off Sale"
		end
		out.ExpectedSellerId = entry.ExpectedSellerId or out.CreatorTargetId
		out.CreatingUniverseId = entry.CreatingUniverseId
		return out
	end
	local function batchDetails(service, itemIds, itemType, name)
		if type(itemIds) ~= "table" then
			error(`Unable to cast {typeof(itemIds)} to Array`, 3)
		end
		local kind = enumArg(itemType, Enum.AvatarItemType, "AvatarItemType").Name
		if #itemIds > 100 then
			error(`{name}: at most 100 item IDs can be requested at once`, 3)
		end
		for _, id in itemIds do
			idArg(id, name)
		end
		throttle(name)
		request(name)
		local userId, out = userOf(service), {}
		for _, id in itemIds do
			local entry = findItem(id, kind)
			if entry then
				table.insert(out, details(entry, userId))
			end
		end
		return out
	end
	for _, name in { "GetItemDetailsAsync", "GetItemDetails" } do
		method(SERVICE, name, function(service, itemId, itemType)
			return itemDetails(service, itemId, itemType, name)
		end)
	end
	for _, name in { "GetBatchItemDetailsAsync", "GetBatchItemDetails" } do
		method(SERVICE, name, function(service, itemIds, itemType)
			return batchDetails(service, itemIds, itemType, name)
		end)
	end

	-- SearchCatalogAsync filters the catalog by the search's fields and pages it by
	-- its Limit. Keywords match names and descriptions without case. Off-sale items
	-- (PriceStatus "Off Sale") need IncludeOffSale. The Collectibles sales type keeps
	-- items with a Collectible, Limited or LimitedUnique restriction, Premium keeps
	-- items with PremiumPricing, and the deprecated TimedOptions returns nothing.
	-- Other category filters than None keep items whose Categories list names them.
	-- Relevance keeps the catalog's order. SortAggregation is not applied.
	local function restricted(entry)
		for _, r in entry.ItemRestrictions or {} do
			if r == "Collectible" or r == "Limited" or r == "LimitedUnique" then
				return true
			end
		end
		return false
	end
	local function search(service, params, name)
		if typeof(params) ~= "CatalogSearchParams" then
			error(`Unable to cast {typeof(params)} to CatalogSearchParams`, 3)
		end
		throttle(name)
		request(name)
		local userId = userOf(service)
		local assetTypes, bundleTypes = {}, {}
		for _, t in params.AssetTypes do
			assetTypes[t.Name] = true
		end
		for _, t in params.BundleTypes do
			bundleTypes[t.Name] = true
		end
		local anyType = next(assetTypes) == nil and next(bundleTypes) == nil
		local keyword = params.SearchKeyword:lower()
		local creator = params.CreatorName:lower()
		local sales, category = params.SalesTypeFilter, params.CategoryFilter
		local found = {}
		if sales ~= Enum.SalesTypeFilter.TimedOptions then
			for index, entry in headless.catalog or {} do
				local kind, price = kindOf(entry), tonumber(entry.Price) or 0
				local text = (`{entry.Name or ""}\n{entry.Description or ""}`):lower()
				local keep = (
					anyType
					or (kind == "Asset" and assetTypes[named(entry.AssetType)])
					or (kind == "Bundle" and bundleTypes[named(entry.BundleType)])
				)
					and (keyword == "" or text:find(keyword, 1, true) ~= nil)
					and price >= params.MinPrice
					and price <= params.MaxPrice
					and (params.IncludeOffSale or entry.PriceStatus ~= "Off Sale")
					and (creator == "" or tostring(entry.CreatorName or ""):lower() == creator)
					and (params.CreatorId == 0 or tonumber(entry.CreatorTargetId) == params.CreatorId)
					and (
						params.CreatorType == Enum.CreatorTypeFilter.All
						or named(entry.CreatorType or "User") == params.CreatorType.Name
					)
					and (sales ~= Enum.SalesTypeFilter.Collectibles or restricted(entry))
					and (sales ~= Enum.SalesTypeFilter.Premium or entry.PremiumPricing ~= nil)
					and (
						category == Enum.CatalogCategoryFilter.None
						or table.find(entry.Categories or {}, category.Name) ~= nil
					)
				if keep then
					table.insert(found, { index = index, entry = entry })
				end
			end
		end
		local sort = params.SortType
		local function number(row, key)
			return tonumber(row.entry[key]) or 0
		end
		table.sort(found, function(a, b)
			local x, y
			if sort == Enum.CatalogSortType.PriceLowToHigh then
				x, y = number(a, "Price"), number(b, "Price")
			elseif sort == Enum.CatalogSortType.PriceHighToLow then
				x, y = -number(a, "Price"), -number(b, "Price")
			elseif sort == Enum.CatalogSortType.MostFavorited then
				x, y = -number(a, "FavoriteCount"), -number(b, "FavoriteCount")
			elseif sort == Enum.CatalogSortType.Bestselling then
				x, y = -number(a, "PurchaseCount"), -number(b, "PurchaseCount")
			elseif sort == Enum.CatalogSortType.RecentlyCreated then
				local p, q = tostring(a.entry.Created or ""), tostring(b.entry.Created or "")
				if p ~= q then
					return p > q
				end
			end
			if x ~= y then
				return x < y
			end
			return a.index < b.index
		end)
		local list = {}
		for _, row in found do
			table.insert(list, details(row.entry, userId))
		end
		return pages("CatalogPages", list, params.Limit)
	end
	for _, name in { "SearchCatalogAsync", "SearchCatalog" } do
		method(SERVICE, name, function(service, params)
			return search(service, params, name)
		end)
	end
	-- Bundles that hold an asset, in catalog order.
	method(SERVICE, "GetBundlesByAssetIdAsync", function(service, assetId, limit)
		local id = idArg(assetId, "GetBundlesByAssetIdAsync")
		limit = if limit == nil then 10 else limit
		if limit ~= 10 and limit ~= 25 and limit ~= 50 and limit ~= 100 then
			error("GetBundlesByAssetIdAsync: limit must be 10, 25, 50 or 100", 2)
		end
		request("GetBundlesByAssetIdAsync")
		local userId, list = userOf(service), {}
		for _, entry in headless.catalog or {} do
			if kindOf(entry) == "Bundle" then
				for _, item in entry.BundledItems or {} do
					if tonumber(item.Id) == id then
						table.insert(list, details(entry, userId))
						break
					end
				end
			end
		end
		return pages("CatalogPages", list, limit)
	end)

	-- Recommendations are the context item's Recommended IDs, or else the other
	-- catalog items of the same asset or bundle type, in catalog order.
	local function hasRestriction(entry, name)
		return table.find(entry.ItemRestrictions or {}, name) ~= nil
	end
	local function recommendedAsset(entry)
		local price = tonumber(entry.Price) or 0
		local premium = entry.PremiumPricing
		return {
			Item = {
				AssetId = tonumber(entry.Id),
				Name = entry.Name or "",
				Price = price,
				PremiumPrice = premium and premium.PremiumPriceInRobux,
			},
			Creator = {
				CreatorId = tonumber(entry.CreatorTargetId) or 0,
				CreatorType = named(entry.CreatorType) or "User",
				Name = entry.CreatorName or "",
			},
			Product = {
				Id = tonumber(entry.ProductId) or 0,
				PriceInRobux = price,
				IsForSale = entry.PriceStatus ~= "Off Sale",
				IsResellable = entry.HasResellers == true,
				IsLimited = hasRestriction(entry, "Limited"),
				IsLimitedUnique = hasRestriction(entry, "LimitedUnique"),
				TotalPrivateSales = 0,
				OffsaleDeadline = entry.OffSaleDeadline,
				IsFree = price == 0,
			},
		}
	end
	local function recommendedBundle(entry, userId)
		local d = details(entry, userId)
		local items = {}
		for _, item in d.BundledItems do
			table.insert(items, {
				Owned = item.Owned,
				Id = item.Id,
				Name = item.Name or "",
				Type = item.Type,
				AssetType = item.AssetType,
				SupportsHeadShapes = item.SupportsHeadShapes == true,
			})
		end
		return {
			Id = d.Id,
			Name = d.Name,
			Description = d.Description,
			BundleType = d.BundleType,
			Items = items,
			Creator = { Id = d.CreatorTargetId, Name = d.CreatorName, Type = d.CreatorType },
			Product = {
				Id = d.ProductId,
				Type = "Bundle",
				IsPublicDomain = d.Price == 0,
				IsForSale = d.PriceStatus ~= "Off Sale",
				PriceInRobux = d.Price,
				PremiumPricing = d.PremiumPricing,
			},
		}
	end
	local function recommendations(kind, context, field, value)
		local list = {}
		if context and type(context.Recommended) == "table" then
			for _, id in context.Recommended do
				local entry = findItem(tonumber(id), kind)
				if entry then
					table.insert(list, entry)
				end
			end
			return list
		end
		for _, entry in headless.catalog or {} do
			if kindOf(entry) == kind and named(entry[field]) == value and entry ~= context then
				table.insert(list, entry)
			end
		end
		return list
	end
	for _, name in { "GetRecommendedAssetsAsync", "GetRecommendedAssets" } do
		method(SERVICE, name, function(_, assetType, contextAssetId)
			assetType = enumArg(assetType, Enum.AvatarAssetType, "AvatarAssetType")
			local id = idArg(if contextAssetId == nil then 0 else contextAssetId, name)
			throttle(name)
			request(name)
			local context = if id ~= 0 then findItem(id, "Asset") else nil
			local out = {}
			for _, entry in recommendations("Asset", context, "AssetType", assetType.Name) do
				table.insert(out, recommendedAsset(entry))
			end
			return out
		end)
	end
	for _, name in { "GetRecommendedBundlesAsync", "GetRecommendedBundles" } do
		method(SERVICE, name, function(service, bundleId)
			local id = idArg(bundleId, name)
			throttle(name)
			request(name)
			local context, out = findItem(id, "Bundle"), {}
			if context then
				local userId = userOf(service)
				for _, entry in recommendations("Bundle", context, "BundleType", named(context.BundleType)) do
					table.insert(out, recommendedBundle(entry, userId))
				end
			end
			return out
		end)
	end

	-- Inventory read access lasts for the player's session once they accept
	-- PromptAllowInventoryReadAccess. Inventories, favorites, head shapes and outfits
	-- need it.
	local granted = {}
	players.PlayerRemoving:Connect(function(player)
		granted[player] = nil
	end)
	local function reader(service, name)
		local player = localPlayer(service, name)
		if not granted[player] then
			error(`{name}: the player has not allowed inventory read access (PromptAllowInventoryReadAccess)`, 3)
		end
		return player
	end
	-- headless.inventories[userId] lists owned items as {AssetId, AssetType, Name,
	-- Created}; assets bought this session that the catalog describes follow them.
	-- 50 a page.
	local function isoAndDate(created)
		if typeof(created) == "DateTime" then
			return created:ToIsoDate(), created
		end
		local date = type(created) == "string" and env.DateTime.fromIsoDate(created)
		date = date or env.DateTime.fromUnixTimestamp(0)
		return date:ToIsoDate(), date
	end
	local function inventory(service, assetTypes, name)
		if type(assetTypes) ~= "table" then
			error(`Unable to cast {typeof(assetTypes)} to Array`, 3)
		end
		local wanted = {}
		for _, t in assetTypes do
			wanted[enumArg(t, Enum.AvatarAssetType, "AvatarAssetType").Name] = true
		end
		local player = reader(service, name)
		request(name)
		local list, seen = {}, {}
		local function add(id, assetType, itemName, created)
			if seen[id] or not wanted[assetType] then
				return
			end
			seen[id] = true
			local iso, date = isoAndDate(created)
			table.insert(list, { AssetId = id, AssetType = assetType, Created = iso, Name = itemName or "", CreatedTime = date })
		end
		for _, item in (headless.inventories or {})[player.UserId] or {} do
			add(tonumber(item.AssetId), named(item.AssetType), item.Name, item.Created)
		end
		local bought = {}
		for id in (headless.ownedAssets or {})[player.UserId] or {} do
			table.insert(bought, id)
		end
		table.sort(bought)
		for _, id in bought do
			local entry = findItem(id, "Asset")
			if entry then
				add(id, named(entry.AssetType), entry.Name, entry.Created)
			end
		end
		return pages("InventoryPages", list, 50)
	end
	for _, name in { "GetInventoryAsync", "GetInventory" } do
		method(SERVICE, name, function(service, assetTypes)
			return inventory(service, assetTypes, name)
		end)
	end
	-- headless.favorites[userId] = {Asset = {ids}, Bundle = {ids}}.
	local function favorites(userId, kind)
		headless.favorites = headless.favorites or {}
		local mine = headless.favorites[userId] or {}
		headless.favorites[userId] = mine
		mine[kind] = mine[kind] or {}
		return mine[kind]
	end
	for _, name in { "GetFavoriteAsync", "GetFavorite" } do
		method(SERVICE, name, function(service, itemId, itemType)
			local id = idArg(itemId, name)
			local kind = enumArg(itemType, Enum.AvatarItemType, "AvatarItemType").Name
			local player = reader(service, name)
			throttle(name)
			request(name)
			return table.find(favorites(player.UserId, kind), id) ~= nil
		end)
	end
	method(SERVICE, "GetHeadShapesAsync", function(service)
		local player = reader(service, "GetHeadShapesAsync")
		request("GetHeadShapesAsync")
		return table.clone((headless.headShapes or {})[player.UserId] or {})
	end)

	-- Outfits are headless.outfits[outfitId] (see GetHumanoidDescriptionFromOutfitIdAsync),
	-- with Owner (a UserId), Name, IsEditable, OutfitType ("Avatar" by default),
	-- Source ("Created" or "Purchased") and PlayerAvatarType. A user's outfits are
	-- those they own, newest (highest ID) first, 50 a page.
	local function outfitInfo(id)
		local fixture = (headless.outfits or {})[id]
		local meta = if type(fixture) == "table" then fixture else {}
		local source = named(meta.Source) or "Created"
		local editable = meta.IsEditable
		if editable == nil then
			editable = source ~= "Purchased"
		end
		local itemName = meta.Name
		if itemName == nil and typeof(fixture) == "Instance" then
			itemName = fixture.Name
		end
		return fixture,
			{
				Id = id,
				Name = itemName or "",
				IsEditable = editable,
				OutfitType = named(meta.OutfitType) or "Avatar",
				Source = source,
				Owner = meta.Owner,
				PlayerAvatarType = named(meta.PlayerAvatarType or meta.RigType) or "R15",
			}
	end
	local function outfits(service, source, outfitType, name)
		source = enumArg(if source == nil then Enum.OutfitSource.All else source, Enum.OutfitSource, "OutfitSource")
		outfitType = enumArg(if outfitType == nil then Enum.OutfitType.All else outfitType, Enum.OutfitType, "OutfitType")
		local player = reader(service, name)
		request(name)
		local ids = {}
		for id in headless.outfits or {} do
			if type(id) == "number" then
				table.insert(ids, id)
			end
		end
		table.sort(ids, function(a, b)
			return a > b
		end)
		local list = {}
		for _, id in ids do
			local _, info = outfitInfo(id)
			if
				info.Owner == player.UserId
				and (source == Enum.OutfitSource.All or info.Source == source.Name)
				and (outfitType == Enum.OutfitType.All or info.OutfitType == outfitType.Name)
			then
				table.insert(list, { Id = id, Name = info.Name, IsEditable = info.IsEditable })
			end
		end
		return pages("OutfitPages", list, 50)
	end
	for _, name in { "GetOutfitsAsync", "GetOutfits" } do
		method(SERVICE, name, function(service, source, outfitType)
			return outfits(service, source, outfitType, name)
		end)
	end
	-- The assets a description wears, by asset type: rigid accessories, body parts,
	-- clothing, face, animations and layered accessories, with names, versions and
	-- head shape support from the catalog when it has them.
	local DESCRIPTION_ASSETS = {
		{ "HatAccessory", "Hat" },
		{ "HairAccessory", "HairAccessory" },
		{ "FaceAccessory", "FaceAccessory" },
		{ "NeckAccessory", "NeckAccessory" },
		{ "ShouldersAccessory", "ShoulderAccessory" },
		{ "FrontAccessory", "FrontAccessory" },
		{ "BackAccessory", "BackAccessory" },
		{ "WaistAccessory", "WaistAccessory" },
		{ "Head", "Head" },
		{ "Face", "Face" },
		{ "Torso", "Torso" },
		{ "RightArm", "RightArm" },
		{ "LeftArm", "LeftArm" },
		{ "LeftLeg", "LeftLeg" },
		{ "RightLeg", "RightLeg" },
		{ "GraphicTShirt", "TShirt" },
		{ "Shirt", "Shirt" },
		{ "Pants", "Pants" },
		{ "ClimbAnimation", "ClimbAnimation" },
		{ "FallAnimation", "FallAnimation" },
		{ "IdleAnimation", "IdleAnimation" },
		{ "JumpAnimation", "JumpAnimation" },
		{ "MoodAnimation", "MoodAnimation" },
		{ "RunAnimation", "RunAnimation" },
		{ "SwimAnimation", "SwimAnimation" },
		{ "WalkAnimation", "WalkAnimation" },
	}
	local function wornAssets(desc)
		local out = {}
		local function add(id, assetType)
			local entry = findItem(id, "Asset")
			if entry and entry.AssetType then
				assetType = named(entry.AssetType)
			end
			local item = Enum.AvatarAssetType[assetType]
			table.insert(out, {
				AssetType = { Id = item.Value, Name = item.Name },
				CurrentVersionId = entry and tonumber(entry.CurrentVersionId) or 0,
				Id = id,
				Name = entry and entry.Name or "",
				SupportsHeadShapes = entry ~= nil and entry.SupportsHeadShapes == true,
			})
		end
		for _, row in DESCRIPTION_ASSETS do
			for id in tostring(desc[row[1]]):gmatch("%d+") do
				if tonumber(id) ~= 0 then
					add(tonumber(id), row[2])
				end
			end
		end
		for _, item in desc:GetAccessories(false) do
			add(item.AssetId, LAYERED_ASSET_TYPES[item.AccessoryType.Name] or "ShirtAccessory")
		end
		return out
	end
	for _, name in { "GetOutfitDetailsAsync", "GetOutfitDetails" } do
		method(SERVICE, name, function(_, outfitId)
			local id = idArg(outfitId, name)
			request(name)
			local fixture, info = outfitInfo(id)
			if fixture == nil then
				error(`{name} failed: no outfit {id} in headless.outfits`, 2)
			end
			local desc = host.describeAvatar(fixture)
			return {
				Assets = wornAssets(desc),
				BodyColors = {
					HeadColor = desc.HeadColor,
					LeftArmColor = desc.LeftArmColor,
					LeftLegColor = desc.LeftLegColor,
					RightArmColor = desc.RightArmColor,
					RightLegColor = desc.RightLegColor,
					TorsoColor = desc.TorsoColor,
				},
				Id = id,
				IsEditable = info.IsEditable,
				Name = info.Name,
				OutfitType = info.OutfitType,
				PlayerAvatarType = info.PlayerAvatarType,
				Scale = {
					BodyType = desc.BodyTypeScale,
					Depth = desc.DepthScale,
					Head = desc.HeadScale,
					Height = desc.HeightScale,
					Proportion = desc.ProportionScale,
					Width = desc.WidthScale,
				},
			}
		end)
	end

	-- The platform avatar rules, as Roblox's avatar rules web API returned them on
	-- 2026-12-20. headless.platformAvatarRules replaces any of the top-level fields.
	local BODY_COLORS = {
		{ 361, "#564236" }, { 192, "#694028" }, { 217, "#7C5C46" }, { 153, "#957977" },
		{ 359, "#AF9483" }, { 352, "#C7AC78" }, { 5, "#D7C59A" }, { 101, "#DA867A" },
		{ 1007, "#A34B4B" }, { 1014, "#AA5500" }, { 38, "#A05F35" }, { 18, "#CC8E69" },
		{ 125, "#EAB892" }, { 1030, "#FFCC99" }, { 133, "#D5733D" }, { 106, "#DA8541" },
		{ 105, "#E29B40" }, { 1017, "#FFAF00" }, { 24, "#F5CD30" }, { 334, "#F8D96D" },
		{ 226, "#FDEA8D" }, { 141, "#27462D" }, { 1021, "#3A7D15" }, { 28, "#287F47" },
		{ 37, "#4B974B" }, { 310, "#5B9A4C" }, { 317, "#7C9C6B" }, { 119, "#A4BD47" },
		{ 1011, "#002060" }, { 1012, "#2154B9" }, { 1010, "#0000FF" }, { 23, "#0D69AC" },
		{ 305, "#527CAE" }, { 102, "#6E99CA" }, { 45, "#B4D2E4" }, { 107, "#008F9C" },
		{ 1018, "#12EED4" }, { 1027, "#9FF3E9" }, { 1019, "#00FFFF" }, { 1013, "#04AFEC" },
		{ 11, "#80BBDC" }, { 1024, "#AFDDFF" }, { 104, "#6B327C" }, { 1023, "#8C5B9F" },
		{ 321, "#A75E9B" }, { 1015, "#AA00AA" }, { 1031, "#6225D1" }, { 1006, "#B480FF" },
		{ 1026, "#B1A7FF" }, { 21, "#C4281C" }, { 1004, "#FF0000" }, { 1032, "#FF00BF" },
		{ 1016, "#FF66CC" }, { 330, "#FF98DC" }, { 9, "#E8BAC8" }, { 1025, "#FFC9C9" },
		{ 364, "#5A4C42" }, { 351, "#BC9B5D" }, { 1008, "#C1BE42" }, { 29, "#A1C48C" },
		{ 1022, "#7F8E64" }, { 151, "#789082" }, { 135, "#74869D" }, { 1020, "#00FF00" },
		{ 1028, "#CCFFCC" }, { 1009, "#FFFF00" }, { 1029, "#FFFFCC" }, { 1003, "#111111" },
		{ 26, "#1B2A35" }, { 199, "#635F62" }, { 194, "#A3A2A5" }, { 1002, "#CDCDCD" },
		{ 208, "#E5E4DF" }, { 1, "#F2F3F3" }, { 1001, "#F8F8F8" },
	}
	local BASIC_BODY_COLORS = {
		{ 364, "#5A4C42" }, { 217, "#7C5C46" }, { 359, "#AF9483" }, { 18, "#CC8E69" },
		{ 125, "#EAB892" }, { 361, "#564236" }, { 192, "#694028" }, { 351, "#BC9B5D" },
		{ 352, "#C7AC78" }, { 5, "#D7C59A" }, { 153, "#957977" }, { 1007, "#A34B4B" },
		{ 101, "#DA867A" }, { 1025, "#FFC9C9" }, { 330, "#FF98DC" }, { 135, "#74869D" },
		{ 305, "#527CAE" }, { 11, "#80BBDC" }, { 1026, "#B1A7FF" }, { 321, "#A75E9B" },
		{ 107, "#008F9C" }, { 310, "#5B9A4C" }, { 317, "#7C9C6B" }, { 29, "#A1C48C" },
		{ 105, "#E29B40" }, { 24, "#F5CD30" }, { 334, "#F8D96D" }, { 199, "#635F62" },
		{ 1002, "#CDCDCD" }, { 1001, "#F8F8F8" },
	}
	local WEARABLE = {
		{ 2, "T-Shirt", 1 }, { 8, "Hat", 3 }, { 11, "Shirt", 1 }, { 12, "Pants", 1 },
		{ 19, "Gear", 1 }, { 27, "Torso", 1 }, { 28, "Right Arm", 1 }, { 29, "Left Arm", 1 },
		{ 30, "Left Leg", 1 }, { 31, "Right Leg", 1 }, { 41, "Hair Accessory", 1 },
		{ 42, "Face Accessory", 1 }, { 43, "Neck Accessory", 1 }, { 44, "Shoulder Accessory", 1 },
		{ 45, "Front Accessory", 1 }, { 46, "Back Accessory", 1 }, { 47, "Waist Accessory", 1 },
		{ 48, "Climb Animation", 1 }, { 50, "Fall Animation", 1 }, { 51, "Idle Animation", 1 },
		{ 52, "Jump Animation", 1 }, { 53, "Run Animation", 1 }, { 54, "Swim Animation", 1 },
		{ 55, "Walk Animation", 1 }, { 61, "Emote Animation", 0 }, { 64, "T-Shirt Accessory", 1 },
		{ 65, "Shirt Accessory", 1 }, { 66, "Pants Accessory", 1 }, { 67, "Jacket Accessory", 1 },
		{ 68, "Sweater Accessory", 1 }, { 69, "Shorts Accessory", 1 },
		{ 70, "Left Shoe Accessory", 1 }, { 71, "Right Shoe Accessory", 1 },
		{ 72, "Dress Skirt Accessory", 1 }, { 76, "Eyebrow Accessory", 1 },
		{ 77, "Eyelash Accessory", 1 }, { 78, "Mood Animation", 1 }, { 79, "Dynamic Head", 1 },
		{ 88, "Face Makeup", 6 }, { 89, "Lip Makeup", 6 }, { 90, "Eye Makeup", 6 },
		{ 97, "Avatar Spawn Effect", 1 },
	}
	local function defaultRules()
		local function palette(list)
			local out = {}
			for _, row in list do
				table.insert(out, { BrickColorId = row[1], HexColor = row[2], Name = BrickColor.new(row[1]).Name })
			end
			return out
		end
		local wearable = {}
		for _, row in WEARABLE do
			table.insert(wearable, { Id = row[1], Name = row[2], MaxNumber = row[3] })
		end
		local function range(min, max)
			return { Min = min, Max = max, Increment = 0.01 }
		end
		return {
			PlayerAvatarTypes = { "R6", "R15" },
			Scales = {
				Height = range(0.9, 1.05),
				Width = range(0.7, 1),
				Head = range(0.95, 1),
				Proportion = range(0, 1),
				BodyType = range(0, 1),
			},
			WearableAssetTypes = wearable,
			BodyColorsPalette = palette(BODY_COLORS),
			BasicBodyColorsPalette = palette(BASIC_BODY_COLORS),
			MinimumDeltaEBodyColorDifference = 11.4,
			ProportionsAndBodyTypeEnabledForUser = true,
			DefaultClothingAssetLists = {
				DefaultShirtAssetIds = {
					855776103,
					855760101,
					855766176,
					855777286,
					855768342,
					855779323,
					855773575,
					855778084,
				},
				DefaultPantAssetIds = {
					855783877,
					855780360,
					855781078,
					855782781,
					855781508,
					855785499,
					855782253,
					855784936,
				},
			},
			BundlesEnabledForUser = true,
			EmotesEnabledForUser = true,
		}
	end
	local function platformRules()
		local rules = defaultRules()
		for key, value in headless.platformAvatarRules or {} do
			rules[key] = deepCopy(value)
		end
		return rules
	end
	for _, name in { "GetAvatarRulesAsync", "GetAvatarRules" } do
		method(SERVICE, name, function()
			request(name)
			return platformRules()
		end)
	end

	-- Default clothing applies when a description lacks a Shirt or Pants and its
	-- torso color is within MinimumDeltaEBodyColorDifference of a leg's color, by the
	-- CIE76 difference in CIELAB. The missing pieces get the first default IDs.
	-- Roblox does not document which colors it compares, the color difference or
	-- which default it picks.
	local function lab(c)
		local function linear(v)
			return if v <= 0.04045 then v / 12.92 else ((v + 0.055) / 1.055) ^ 2.4
		end
		local r, g, b = linear(c.R), linear(c.G), linear(c.B)
		local x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
		local y = 0.2126 * r + 0.7152 * g + 0.0722 * b
		local z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
		local function f(t)
			return if t > 216 / 24389 then t ^ (1 / 3) else (24389 / 27 * t + 16) / 116
		end
		local fx, fy, fz = f(x), f(y), f(z)
		return 116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)
	end
	local function deltaE(a, b)
		local l1, a1, b1 = lab(a)
		local l2, a2, b2 = lab(b)
		return math.sqrt((l1 - l2) ^ 2 + (a1 - a2) ^ 2 + (b1 - b2) ^ 2)
	end
	local function withDefaultClothing(desc, rules)
		if desc.Shirt ~= 0 and desc.Pants ~= 0 then
			return nil
		end
		local least = tonumber(rules.MinimumDeltaEBodyColorDifference) or 0
		if deltaE(desc.TorsoColor, desc.LeftLegColor) >= least and deltaE(desc.TorsoColor, desc.RightLegColor) >= least then
			return nil
		end
		local lists = rules.DefaultClothingAssetLists or {}
		local copy = desc:Clone()
		if copy.Shirt == 0 then
			copy.Shirt = (lists.DefaultShirtAssetIds or {})[1] or 0
		end
		if copy.Pants == 0 then
			copy.Pants = (lists.DefaultPantAssetIds or {})[1] or 0
		end
		return copy
	end
	for _, name in { "CheckApplyDefaultClothingAsync", "CheckApplyDefaultClothing" } do
		method(SERVICE, name, function(_, desc)
			descriptionArg(desc, name)
			request(name)
			return withDefaultClothing(desc, platformRules())
		end)
	end
	-- ConformToAvatarRulesAsync clamps the scales to the rules' ranges, keeps at most
	-- each wearable type's MaxNumber of rigid and layered accessories, in order, and
	-- applies default clothing. Accessory position, rotation and scale adjustments
	-- and the remapping of classic heads and faces to Dynamic Heads are not
	-- simulated, as Roblox does not publish the bounds' use or the mapping.
	local SCALES = {
		Height = "HeightScale",
		Width = "WidthScale",
		Head = "HeadScale",
		Proportion = "ProportionScale",
		BodyType = "BodyTypeScale",
	}
	local RIGID_WEARABLE = {
		HatAccessory = "Hat",
		HairAccessory = "Hair Accessory",
		FaceAccessory = "Face Accessory",
		NeckAccessory = "Neck Accessory",
		ShouldersAccessory = "Shoulder Accessory",
		FrontAccessory = "Front Accessory",
		BackAccessory = "Back Accessory",
		WaistAccessory = "Waist Accessory",
	}
	local function conform(desc, rules)
		local copy = desc:Clone()
		for key, prop in SCALES do
			local range = (rules.Scales or {})[key]
			if type(range) == "table" and range.Min and range.Max then
				copy[prop] = math.clamp(copy[prop], range.Min, range.Max)
			end
		end
		local most = {}
		for _, row in rules.WearableAssetTypes or {} do
			most[row.Name] = row.MaxNumber
		end
		for prop, wearable in RIGID_WEARABLE do
			local limit = most[wearable]
			if limit then
				local ids = {}
				for id in copy[prop]:gmatch("%d+") do
					if #ids < limit then
						table.insert(ids, id)
					end
				end
				copy[prop] = table.concat(ids, ",")
			end
		end
		local layered, kept, count = copy:GetAccessories(false), {}, {}
		table.sort(layered, function(a, b)
			return (a.Order or 0) < (b.Order or 0)
		end)
		for _, item in layered do
			local assetType = LAYERED_ASSET_TYPES[item.AccessoryType.Name]
			local wearable = assetType and Enum.AvatarAssetType[assetType]
			local limit = math.huge
			for _, row in rules.WearableAssetTypes or {} do
				if wearable and row.Id == wearable.Value then
					limit = row.MaxNumber
				end
			end
			local key = item.AccessoryType.Name
			count[key] = (count[key] or 0) + 1
			if count[key] <= limit then
				table.insert(kept, item)
			end
		end
		if #kept < #layered then
			copy:SetAccessories(kept, false)
		end
		return withDefaultClothing(copy, rules) or copy
	end
	for _, name in { "ConformToAvatarRulesAsync", "ConformToAvatarRules" } do
		method(SERVICE, name, function(_, desc)
			descriptionArg(desc, name)
			request(name)
			return conform(desc, platformRules())
		end)
	end

	-- Prompts work on clients, for the LocalPlayer, and do not yield. Each is appended
	-- to headless.avatarPrompts as {player, prompt, ...} and answered on the next
	-- resumption point by headless.avatarPrompt: true accepts, false or nil declines
	-- (PermissionDenied), and a function(player, prompt, details) returns true, false, an
	-- AvatarPromptResult or, for CreateOutfit, a CreateOutfitFailure, by value or name,
	-- and optionally the name the player typed, for CreateOutfit and RenameOutfit.
	-- details is the prompt's record.
	-- prompt is "AllowInventoryReadAccess", "SaveAvatar", "CreateOutfit",
	-- "DeleteOutfit", "RenameOutfit", "UpdateOutfit" or "SetFavorite". An accepted
	-- outfit prompt fails for an outfit the player does not own or cannot edit.
	headless.avatarPrompts = {}
	for _, name in {
		"PromptAllowInventoryReadAccessCompleted",
		"PromptCreateOutfitCompleted",
		"PromptDeleteOutfitCompleted",
		"PromptRenameOutfitCompleted",
		"PromptSaveAvatarCompleted",
		"PromptSetFavoriteCompleted",
		"PromptUpdateOutfitCompleted",
	} do
		host.property(SERVICE, name, function(o)
			return event(o, name)
		end)
	end
	local Result = Enum.AvatarPromptResult
	local function decide(player, prompt, details)
		local rule, verdict, typed = headless.avatarPrompt, nil, nil
		if type(rule) == "function" then
			verdict, typed = rule(player, prompt, details)
		else
			verdict = rule
		end
		if type(verdict) == "string" then
			local ok, item = pcall(function()
				return Result[verdict]
			end)
			if not ok then
				ok, item = pcall(function()
					return Enum.CreateOutfitFailure[verdict]
				end)
			end
			verdict = if ok then item else nil
		end
		if verdict == true then
			return Result.Success, nil, typed
		elseif typeof(verdict) == "EnumItem" and verdict.EnumType == Result then
			return verdict, nil, typed
		elseif typeof(verdict) == "EnumItem" and verdict.EnumType == Enum.CreateOutfitFailure then
			return Result.Failed, verdict, typed
		end
		return Result.PermissionDenied, nil, typed
	end
	local function prompt(service, name, kind, record, answer)
		local player = localPlayer(service, name)
		record.player, record.prompt = player, kind
		table.insert(headless.avatarPrompts, record)
		env.task.defer(function()
			local result, failure, typed = decide(player, kind, record)
			local args = table.pack(answer(player, result, failure, typed))
			if not host.isDestroyed(service) then
				event(service, name .. "Completed"):fire(table.unpack(args, 1, args.n))
			end
		end)
	end
	method(SERVICE, "PromptAllowInventoryReadAccess", function(service)
		prompt(service, "PromptAllowInventoryReadAccess", "AllowInventoryReadAccess", {}, function(player, result)
			-- This prompt makes no web request, so it only succeeds or is denied.
			if result ~= Result.Success then
				return Result.PermissionDenied
			end
			granted[player] = true
			return result
		end)
	end)
	local function rigArg(value)
		return enumArg(value, Enum.HumanoidRigType, "HumanoidRigType")
	end
	method(SERVICE, "PromptSaveAvatar", function(service, desc, rigType)
		descriptionArg(desc, "PromptSaveAvatar")
		rigType = rigArg(rigType)
		local record = { description = desc, rigType = rigType }
		prompt(service, "PromptSaveAvatar", "SaveAvatar", record, function(player, result)
			if result == Result.Success then
				headless.avatars = headless.avatars or {}
				headless.avatars[player.UserId] = { Description = desc:Clone(), RigType = rigType.Name }
			end
			return result, desc
		end)
	end)
	local function nextOutfitId()
		local top = 0
		for id in headless.outfits or {} do
			if type(id) == "number" and id > top then
				top = id
			end
		end
		return top + 1
	end
	method(SERVICE, "PromptCreateOutfit", function(service, desc, rigType, options, outfitType)
		descriptionArg(desc, "PromptCreateOutfit")
		rigType = rigArg(rigType)
		if options ~= nil and (type(options) ~= "table" or next(options) ~= nil) then
			error("PromptCreateOutfit: outfitOptions is reserved and must be empty", 2)
		end
		if outfitType ~= nil then
			outfitType = enumArg(outfitType, Enum.OutfitType, "OutfitType")
			if outfitType ~= Enum.OutfitType.Avatar and outfitType ~= Enum.OutfitType.Makeup then
				error("PromptCreateOutfit: outfitType must be Avatar or Makeup", 2)
			end
		end
		local record = { description = desc, rigType = rigType, outfitType = outfitType }
		prompt(service, "PromptCreateOutfit", "CreateOutfit", record, function(player, result, failure, typed)
			if result == Result.Failed then
				return result, failure or Enum.CreateOutfitFailure.Other
			elseif result ~= Result.Success then
				return result, nil
			end
			headless.outfits = headless.outfits or {}
			local id = nextOutfitId()
			headless.outfits[id] = {
				Description = desc:Clone(),
				Name = if type(typed) == "string" then typed else "Outfit",
				Owner = player.UserId,
				IsEditable = true,
				OutfitType = if outfitType then outfitType.Name else "Avatar",
				Source = "Created",
				PlayerAvatarType = rigType.Name,
			}
			record.outfitId = id
			return result, nil
		end)
	end)
	-- An outfit the player owns and can edit, as a table fixture to change in place.
	local function editable(player, id)
		local fixture, info = outfitInfo(id)
		if fixture == nil or info.Owner ~= player.UserId or not info.IsEditable then
			return nil
		end
		if type(fixture) ~= "table" then
			fixture = { Description = fixture }
			headless.outfits[id] = fixture
		end
		return fixture
	end
	method(SERVICE, "PromptDeleteOutfit", function(service, outfitId)
		local id = idArg(outfitId, "PromptDeleteOutfit")
		prompt(service, "PromptDeleteOutfit", "DeleteOutfit", { outfitId = id }, function(player, result)
			if result ~= Result.Success then
				return result
			elseif not editable(player, id) then
				return Result.Failed
			end
			headless.outfits[id] = nil
			return result
		end)
	end)
	method(SERVICE, "PromptRenameOutfit", function(service, outfitId)
		local id = idArg(outfitId, "PromptRenameOutfit")
		prompt(service, "PromptRenameOutfit", "RenameOutfit", { outfitId = id }, function(player, result, _, typed)
			if result ~= Result.Success then
				return result
			end
			local fixture = editable(player, id)
			if not fixture then
				return Result.Failed
			end
			if type(typed) == "string" then
				fixture.Name = typed
			end
			return result
		end)
	end)
	method(SERVICE, "PromptUpdateOutfit", function(service, outfitId, desc, rigType)
		local id = idArg(outfitId, "PromptUpdateOutfit")
		descriptionArg(desc, "PromptUpdateOutfit")
		rigType = rigArg(rigType)
		local record = { outfitId = id, description = desc, rigType = rigType }
		prompt(service, "PromptUpdateOutfit", "UpdateOutfit", record, function(player, result)
			if result ~= Result.Success then
				return result
			end
			local fixture = editable(player, id)
			if not fixture then
				return Result.Failed
			end
			-- The new description replaces the outfit's; its details stay.
			for key in table.clone(fixture) do
				if
					key ~= "Name"
					and key ~= "Owner"
					and key ~= "IsEditable"
					and key ~= "OutfitType"
					and key ~= "Source"
				then
					fixture[key] = nil
				end
			end
			fixture.Description = desc:Clone()
			fixture.PlayerAvatarType = rigType.Name
			return result
		end)
	end)
	method(SERVICE, "PromptSetFavorite", function(service, itemId, itemType, shouldFavorite)
		local id = idArg(itemId, "PromptSetFavorite")
		local kind = enumArg(itemType, Enum.AvatarItemType, "AvatarItemType")
		if type(shouldFavorite) ~= "boolean" then
			error(`Unable to cast {typeof(shouldFavorite)} to bool`, 2)
		end
		throttle("PromptSetFavorite")
		local record = { itemId = id, itemType = kind, favorite = shouldFavorite }
		prompt(service, "PromptSetFavorite", "SetFavorite", record, function(player, result)
			if result == Result.Success then
				local list = favorites(player.UserId, kind.Name)
				local at = table.find(list, id)
				if shouldFavorite and not at then
					table.insert(list, id)
				elseif not shouldFavorite and at then
					table.remove(list, at)
				end
			end
			return result
		end)
	end)
end
