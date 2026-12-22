-- RecommendationService, ModerationService and IntegrityService, from fixtures.
-- Nothing reaches Roblox. Messages quoted from Studio were read on 2026-12-22.
return function(host, env, signal)
	local method, headless, task = host.method, env.headless, env.task
	local game = env.game
	local function shown(v)
		return if type(v) == "number" then "double" else typeof(v)
	end
	local function onServer(service)
		return host.contextOf(service) == nil
	end
	local function required(v, n)
		if v == nil then
			error(`Argument {n} missing or nil`, 3)
		end
		return v
	end
	local function dictionary(v, n)
		if type(required(v, n)) ~= "table" then
			error(`Unable to cast {shown(v)} to Dictionary`, 3)
		end
		return v
	end
	local function text(v, n)
		if type(required(v, n)) ~= "string" then
			error(`Unable to cast {shown(v)} to string`, 3)
		end
		return v
	end
	local function enum(v, kind, n)
		if typeof(required(v, n)) ~= "EnumItem" or v.EnumType ~= kind then
			error(`Unable to cast {shown(v)} to {(string.gsub(tostring(kind), "^Enum%.", ""))}`, 3)
		end
		return v
	end
	local function deepCopy(v)
		if type(v) ~= "table" then
			return v
		end
		local out = {}
		for k, x in v do
			out[k] = deepCopy(x)
		end
		return out
	end
	local ids = 0
	local function newId(prefix)
		ids += 1
		return string.format("%s-%08x-%04x", prefix, host.seed, ids)
	end

	-- Recommendations. Items live here, newest last, starting with those in
	-- headless.recommendations.items. Studio's requests fail with HTTP 403, as
	-- Roblox documents, until a test sets headless.recommendations.
	local items
	local CONFIGS = {
		MaximizeTimespent = true,
		MaximizeReactions = true,
		MaximizePlays = true,
		MaximizeEngagement = true,
		PlayerSpecific = true,
		RecentlyAdded = true,
		MaximizeJoins = true,
		PlayerOwnedItems = true,
	}
	local function all()
		if not items then
			items = {}
			for _, given in (headless.recommendations or {}).items or {} do
				local item = deepCopy(given)
				item.ItemId = item.ItemId or newId("item")
				item.ReferenceId = item.ReferenceId or ""
				item.Creator = item.Creator or { CreatorId = 0, CreatorType = Enum.CreatorType.User }
				item.Attributes, item.CustomTags = item.Attributes or {}, item.CustomTags or {}
				item.Visibility = item.Visibility or Enum.RecommendationItemVisibility.Public
				table.insert(items, item)
			end
		end
		return items
	end
	local function request(what)
		task.wait()
		local fixture = headless.recommendations
		if fixture == nil and headless.studio then
			error(`{what} - HTTP 403 (Forbidden)`, 3)
		elseif fixture and fixture.error then
			error(`{what} - {fixture.error}`, 3)
		end
	end
	local function find(id, what)
		for i, item in all() do
			if item.ItemId == id then
				return item, i
			end
		end
		error(`{what} - HTTP 404 (Not Found)`, 3)
	end
	-- An item as the methods return it.
	local function view(item, tracingId)
		return {
			ItemId = item.ItemId,
			ReferenceId = item.ReferenceId,
			TracingId = tracingId,
			Creator = deepCopy(item.Creator),
			Attributes = deepCopy(item.Attributes),
			CustomTags = deepCopy(item.CustomTags),
			Visibility = item.Visibility,
		}
	end
	local FIELDS = {
		ReferenceId = "string",
		Duration = "number",
		Attributes = "table",
		CustomTags = "table",
		Creator = "table",
		Visibility = Enum.RecommendationItemVisibility,
		ContentType = Enum.RecommendationItemContentType,
	}
	local function apply(item, given, what)
		for key, kind in FIELDS do
			local v = given[key]
			if v == nil then
				continue
			end
			local fits = if type(kind) == "string" then type(v) == kind else typeof(v) == "EnumItem" and v.EnumType == kind
			if key == "CustomTags" and fits then
				for _, tag in v do
					fits = fits and type(tag) == "string" and not string.find(tag, ",", 1, true)
				end
			end
			if not fits then
				error(`{what} - HTTP 400 (Bad Request)`, 3)
			end
		end
		for key in FIELDS do
			if given[key] ~= nil then
				item[key] = deepCopy(given[key])
			end
		end
	end
	local function serverScript(service, name)
		if not onServer(service) then
			error(`{name} must run as Server Script.`, 3)
		end
	end
	method("RecommendationService", "RegisterItemAsync", function(service, player, given)
		required(player, 1)
		dictionary(given, 2)
		serverScript(service, "RegisterItemAsync")
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error("Argument 1 is invalid: expected 'Player' instance type", 2)
		end
		local what = "Failed to register recommendation item"
		request(what)
		if given.ReferenceId == nil or given.ContentType == nil then
			error(`{what} - HTTP 400 (Bad Request)`, 2)
		end
		local item = {
			ItemId = newId("item"),
			Creator = { CreatorId = player.UserId, CreatorType = Enum.CreatorType.User },
			Attributes = {},
			CustomTags = {},
			Visibility = Enum.RecommendationItemVisibility.Public,
		}
		apply(item, given, what)
		table.insert(all(), item)
		return { ItemId = item.ItemId, ReferenceId = item.ReferenceId }
	end)
	method("RecommendationService", "GetRecommendationItemAsync", function(service, id)
		text(id, 1)
		serverScript(service, "GetRecommendationItemAsync")
		local what = "Failed to get recommendation item"
		request(what)
		return view(find(id, what), "")
	end)
	method("RecommendationService", "UpdateItemAsync", function(service, given)
		dictionary(given, 1)
		serverScript(service, "UpdateItemAsync")
		local what = "Failed to update recommendation item"
		request(what)
		apply(find(given.ItemId, what), given, what)
	end)
	method("RecommendationService", "RemoveItemAsync", function(service, id)
		text(id, 1)
		local what = "Failed to remove recommendation item"
		request(what)
		local item, at = find(id, what)
		local context = host.contextOf(service)
		if context and item.Creator.CreatorId ~= context.player.UserId then
			error(`{what} - HTTP 403 (Forbidden)`, 2)
		end
		table.remove(all(), at)
	end)
	-- Roblox's ranking learns from logged events, which cannot be modelled here:
	-- headless.recommendations.rank(items, request) orders the public items, or else
	-- they come newest first, those with a boosted tag before the rest.
	method("RecommendationService", "GenerateItemListAsync", function(service, given)
		dictionary(given, 1)
		if type(given.ConfigName) ~= "string" or given.ConfigName == "" then
			error("generateItemListAsync: ConfigName must be provided", 2)
		elseif type(given.LocationId) ~= "string" or given.LocationId == "" then
			error("generateItemListAsync: LocationId must be provided", 2)
		end
		local what = "Failed to fetch recommendation items"
		request(what)
		local context, config = host.contextOf(service), given.ConfigName
		local size = given.PageSize or 10
		local userId = tonumber((given.CustomContexts or {}).UserId)
		if
			not CONFIGS[config]
			or type(size) ~= "number"
			or size < 1
			or (config == "PlayerOwnedItems" and not context)
			or (userId == nil and (not context or config == "PlayerSpecific"))
		then
			error(`{what} - HTTP 400 (Bad Request)`, 2)
		end
		local list = {}
		for i = #all(), 1, -1 do
			local item = items[i]
			local public = item.Visibility == Enum.RecommendationItemVisibility.Public
			local creator = item.Creator.CreatorId
			local included = if config == "PlayerOwnedItems"
				then creator == context.player.UserId
				elseif config == "PlayerSpecific" then public and creator == userId
				else public
			if included then
				table.insert(list, item)
			end
		end
		local rank = (headless.recommendations or {}).rank
		if string.match(config, "^Maximize") then
			if type(rank) == "function" then
				list = rank(list, given)
			elseif given.BoostCustomTags then
				local boosted, rest = {}, {}
				for _, item in list do
					local hit = false
					for _, tag in given.BoostCustomTags do
						hit = hit or table.find(item.CustomTags, tag) ~= nil
					end
					table.insert(if hit then boosted else rest, item)
				end
				list = table.move(rest, 1, #rest, #boosted + 1, boosted)
			end
		end
		local entries = {}
		for i, item in list do
			entries[i] = view(item, newId("trace"))
		end
		return host.pages("RecommendationPages", entries, math.floor(size))
	end)
	-- Events are logged on clients. Studio sends none, so this keeps them all in
	-- headless.recommendationEvents for a test to read.
	headless.recommendationEvents = {}
	local function log(service, shownAs, entry)
		local context = host.contextOf(service)
		if not context then
			error(`{shownAs} should only be called with Client Run Context`, 3)
		end
		entry.player = context.player
		table.insert(headless.recommendationEvents, entry)
	end
	local function details(v)
		if v ~= nil and type(v) ~= "table" then
			error(`Unable to cast {shown(v)} to Dictionary`, 3)
		end
		return deepCopy(v or {})
	end
	for name, kind in { LogActionEvent = Enum.RecommendationActionType, LogImpressionEvent = Enum.RecommendationImpressionType } do
		method("RecommendationService", name, function(service, what, itemId, tracingId, more)
			-- Studio names LogImpressionEvent in both methods' message.
			log(service, "LogImpressionEvent", {
				kind = if name == "LogActionEvent" then "action" else "impression",
				type = enum(what, kind, 1),
				itemId = text(itemId, 2),
				tracingId = text(tracingId, 3),
				details = details(more),
			})
		end)
	end
	method("RecommendationService", "LogPreferenceEvent", function(service, what, target, targetId, tracingId, itemId)
		log(service, "LogPreferenceEvent", {
			kind = "preference",
			type = enum(what, Enum.RecommendationPreferenceType, 1),
			targetType = enum(target, Enum.RecommendationPreferenceTargetType, 2),
			targetId = text(targetId, 3),
			tracingId = text(tracingId, 4),
			itemId = text(itemId, 5),
		})
	end)

	-- Moderation reviews of captures, on the server. headless.moderation.review, a
	-- result or a function of the entry returning one, decides a review after
	-- headless.moderation.reviewTime seconds, a frame by default: a table of State and
	-- ModerationResult, or else Completed with no violation. Events no processor
	-- acknowledges come again every headless.moderation.pollTime seconds, 10 by default;
	-- Roblox does not document its times. headless.reviewableContent lists the content.
	headless.reviewableContent = {}
	local keys, byId, processors, polling = {}, {}, {}, false
	local function moderation()
		return headless.moderation or {}
	end
	method("ModerationService", "CreateReviewableContentKey", function(service, content)
		required(content, 1)
		if not onServer(service) then
			error("CreateReviewableContentKey() can only be called on the server", 2)
		elseif typeof(content) ~= "Content" then
			error(`Unable to cast {shown(content)} to Content`, 2)
		end
		local kind
		if content.SourceType == Enum.ContentSourceType.Object then
			local o = content.Object
			kind = if o and o:IsA("VideoCapture") then "Video" elseif o and o:IsA("ScreenshotCapture") then "Image" else nil
		elseif content.SourceType == Enum.ContentSourceType.Uri and string.match(content.Uri, "^rbxtemp://capture%d+$") then
			kind = "Image"
		end
		if not kind then
			error("Unsupported content format", 2)
		end
		local key = newId("content")
		keys[key] = { kind = kind, content = content }
		return key
	end)
	local function live()
		local list = {}
		for _, p in processors do
			if p.connection.Connected then
				table.insert(list, p)
			end
		end
		processors = list
		return list
	end
	local function deliver(entry)
		for _, p in table.clone(live()) do
			local event = { Id = entry.id, State = entry.state, Ref = entry.ref, ModerationResult = deepCopy(entry.result) }
			local ok, handled = pcall(p.callback, event)
			if not ok then
				env.warn(`ModerationService processor failed: {handled}`)
			elseif handled == true then
				entry.acknowledged = true
				return
			end
		end
	end
	local function poll()
		if polling then
			return
		end
		polling = true
		host.onServer(function()
			task.defer(function()
				while true do
					local waiting = false
					for _, entry in table.clone(headless.reviewableContent) do
						if entry.state ~= Enum.ReviewableContentState.Pending and not entry.acknowledged and #live() > 0 then
							deliver(entry)
							waiting = waiting or not entry.acknowledged
						end
					end
					if not waiting or #live() == 0 then
						break
					end
					task.wait(moderation().pollTime or 10)
				end
				polling = false
			end)
		end)
	end
	method("ModerationService", "BindReviewableContentEventProcessor", function(service, priority, callback)
		if not onServer(service) then
			error("BindReviewableContentEventProcessor() may only be called on the server", 2)
		elseif type(required(priority, 1)) ~= "number" then
			error(`Unable to cast {shown(priority)} to int`, 2)
		elseif type(required(callback, 2)) ~= "function" then
			error(`Unable to cast {shown(callback)} to function`, 2)
		end
		local entry = { priority = priority, callback = callback, connection = signal():Connect(callback) }
		local at = 1
		while processors[at] and processors[at].priority <= priority do
			at += 1
		end
		table.insert(processors, at, entry)
		poll()
		return entry.connection
	end)
	method("ModerationService", "CreateReviewableContentAsync", function(service, config)
		dictionary(config, 1)
		if not onServer(service) then
			error("CreateReviewableContentAsync() can only be called on the server", 2)
		elseif config.Id ~= nil and type(config.Id) ~= "string" then
			error("CreateReviewableContentAsync() Id must be a string", 2)
		elseif config.Ref ~= nil and type(config.Ref) ~= "string" then
			error("CreateReviewableContentAsync() Ref must be a string", 2)
		elseif type(config.Content) ~= "table" or #config.Content ~= 1 then
			error("CreateReviewableContentAsync() Content must list one item", 2)
		end
		local given = config.Content[1]
		local item = type(given) == "table" and (given.Image or given.Video)
		local key = type(item) == "table" and keys[item.ContentKey]
		if not key or type(item.UserId) ~= "number" or key.kind ~= (if given.Image then "Image" else "Video") then
			error("CreateReviewableContentAsync() needs an Image or Video with a UserId and its ContentKey", 2)
		end
		task.wait()
		if moderation().allowed == false then
			error("CreateReviewableContentAsync() is not available to this universe", 2)
		end
		local id = config.Id or newId("review")
		if byId[id] then
			error(`CreateReviewableContentAsync() reviewable content '{id}' already exists`, 2)
		end
		local entry = {
			id = id,
			ref = config.Ref,
			kind = key.kind,
			userId = item.UserId,
			state = Enum.ReviewableContentState.Pending,
			acknowledged = false,
		}
		byId[id] = entry
		table.insert(headless.reviewableContent, entry)
		host.onServer(function()
			task.delay(moderation().reviewTime or 0, function()
				local review = moderation().review
				if type(review) == "function" then
					review = review(entry)
				end
				review = review or { ModerationResult = { Category = Enum.ModerationResultCategory.NoViolationDetected } }
				entry.state = review.State or Enum.ReviewableContentState.Completed
				entry.result = deepCopy(review.ModerationResult)
				poll()
			end)
		end)
		return id
	end)

	-- Device trust. A player's level, headless.users[userId].DeviceTrustLevel, arrives
	-- the frame after they join, never in Studio, and EvaluatePlayerDeviceTrust then runs
	-- once for them with headless.users[userId].DeviceTrustMeasures, each true unless
	-- given. Rejected players are kicked; a callback has 30 seconds to answer, since
	-- Roblox does not document how long.
	local MEASURES = { "IsPlatformVersionSecure", "IsPlatformBootSecure", "IsAppSecure" }
	local evaluate
	host.derive("IntegrityService", {
		EvaluatePlayerDeviceTrust = {
			function()
				error(
					"EvaluatePlayerDeviceTrust is a callback member of IntegrityService; you can only set the callback value, get is not available",
					0
				)
			end,
			function(service, fn)
				if not onServer(service) then
					error("EvaluatePlayerDeviceTrust can only be set on the server", 0)
				elseif fn ~= nil and type(fn) ~= "function" then
					error(`Unable to cast {shown(fn)} to function`, 0)
				end
				evaluate = fn
				return true
			end,
		},
	})
	local function judge(player)
		local players = game:GetService("Players")
		if player.Parent ~= players then
			return
		end
		if player.DeviceTrustLevel == Enum.PlayerDeviceTrustLevel.Pending then
			return
		end
		host.propertyChanged(player, "DeviceTrustLevel")
		for _, copy in host.replicas(player) do
			if copy.Parent and copy.Parent.LocalPlayer == copy then
				host.onCopy(copy, function()
					host.propertyChanged(copy, "DeviceTrustLevel")
				end)
			end
		end
		if not evaluate then
			return
		end
		local given = ((headless.users or {})[player.UserId] or {}).DeviceTrustMeasures or {}
		local measures = {}
		for _, name in MEASURES do
			measures[name] = given[name] ~= false
		end
		local late = false
		task.delay(30, function()
			late = true
		end)
		local answer = evaluate(player, measures)
		if late or type(answer) ~= "table" or answer.Action ~= Enum.PlayerDeviceTrustDecision.Reject then
			return
		end
		local message = answer.Message
		if type(message) ~= "string" or host.filterText(message, player.UserId) ~= message then
			message = nil
		end
		player:Kick(message)
	end
	-- A check takes a frame. Studio checks nothing, so nothing is scheduled there.
	local joined = {}
	function host.trustChecked(player)
		return joined[player] ~= nil and host.clock() > joined[player]
	end
	local function watch(player)
		joined[player] = host.clock()
		if not headless.studio then
			task.delay(0, judge, player)
		end
	end
	host.onServer(function()
		for _, player in game:GetService("Players"):GetPlayers() do
			watch(player)
		end
		game:GetService("Players").PlayerAdded:Connect(watch)
	end)
end
