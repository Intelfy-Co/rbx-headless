-- Local state and events shared by server scripts and simulated clients.
return function(host, env, heartbeat, signal)
	local method, property = host.method, host.property
	local headless = env.headless
	local limits = {}
	headless.missingAssets = {}
	headless.limits = limits
	function host.limit(name)
		limits[name] = (limits[name] or 0) + 1
	end
	for class, names in
		{
			ProximityPromptService = {
				"PromptTriggered",
				"PromptButtonHoldBegan",
				"PromptButtonHoldEnded",
			},
			TextChatCommand = { "Triggered" },
			TeleportService = { "TeleportInitFailed", "LocalPlayerArrivedFromTeleport" },
			Instance = {
				"AncestryChanged",
				"ChildRemoved",
				"DescendantRemoving",
				"Destroying",
				"Changed",
				"AttributeChanged",
			},
			Player = { "Chatted", "Idled", "OnTeleport", "EmotesLoaded" },
			ProximityPrompt = {
				"Triggered",
				"TriggerEnded",
				"PromptButtonHoldBegan",
				"PromptButtonHoldEnded",
			},
			ClickDetector = { "MouseClick", "RightMouseClick", "MouseHoverEnter", "MouseHoverLeave" },
			Tool = { "Activated", "Deactivated", "Equipped", "Unequipped" },
			Mouse = { "Button1Down", "Button1Up", "Button2Down", "Button2Up", "Move", "Idle", "WheelForward", "WheelBackward", "KeyDown", "KeyUp", "keyDown" },
			ServiceProvider = { "ServiceAdded", "ServiceRemoving", "Close" },
			DataModel = { "ServerRestartScheduled", "ServerLowMemoryWarning", "GraphicsQualityChangeRequest", "ServerLifecycleChanged", "ClientMemoryPressureChanged" },
			ContextActionService = { "LocalToolEquipped", "LocalToolUnequipped" },
			Humanoid = {
				"HealthChanged",
				"Seated",
				"Climbing",
				"Swimming",
				"PlatformStanding",
				"GettingUp",
				"FallingDown",
				"Ragdoll",
			},
			GuiButton = {
				"Activated",
				"MouseButton1Click",
				"MouseButton1Down",
				"MouseButton1Up",
				"MouseButton2Click",
				"MouseButton2Down",
				"MouseButton2Up",
				"SecondaryActivated",
			},
			TextBox = { "Focused", "FocusLost", "ReturnPressedFromOnScreenKeyboard" },
			GuiService = { "MenuOpened", "MenuClosed" },
			GuiBase2d = { "SelectionChanged" },
			GuiObject = {
				"SelectionLost",
				"SelectionGained",
				"MouseEnter",
				"MouseLeave",
				"MouseMoved",
				"MouseWheelForward",
				"MouseWheelBackward",
				"InputBegan",
				"InputChanged",
				"InputEnded",
			},
			UserInputService = {
				"InputBegan",
				"InputEnded",
				"InputChanged",
				"JumpRequest",
				"LastInputTypeChanged",
				"TouchTap",
				"WindowFocused",
				"WindowFocusReleased",
				"TextBoxFocused",
				"TextBoxFocusReleased",
				"TouchStarted",
				"TouchEnded",
				"TouchMoved",
				"TouchTapInWorld",
				"TouchSwipe",
				"TouchPan",
				"TouchPinch",
				"TouchRotate",
				"TouchLongPress",
				"TouchDrag",
				"GamepadConnected",
				"GamepadDisconnected",
				"PointerAction",
				"DeviceAccelerationChanged",
				"DeviceGravityChanged",
				"DeviceRotationChanged",
			},
			MarketplaceService = {
				"PromptProductPurchaseFinished",
				"PromptPurchaseFinished",
				"PromptBulkPurchaseFinished",
				"PromptPremiumPurchaseFinished",
				"PromptSubscriptionPurchaseFinished",
				"PromptRobloxSubscriptionPurchaseFinished",
				"PromptBundlePurchaseFinished",
			},
			Players = { "PlayerChatted", "UserSubscriptionStatusChanged", "PlayerMembershipChanged" },
			Sound = { "Ended", "Loaded", "Played", "Stopped", "Paused", "Resumed", "DidLoop" },
		}
	do
		for _, key in names do
			property(class, key, function(o)
				return host.event(o, key)
			end)
		end
	end
	-- Functions bound with BindToRenderStep run each frame in priority order, lowest
	-- first and ties in the order they were bound, before RenderStepped fires.
	local binds = {}
	for _, name in { "RenderStepped", "PreRender", "PreAnimation", "PreSimulation", "PostSimulation", "Stepped" } do
		local events = {}
		property("RunService", name, function(service)
			if not events[service] then
				local s = signal()
				s.name, s.class = name, "RunService"
				events[service] = s
				local stages = host.phases.stages
				stages[name] = stages[name] or {}
				table.insert(stages[name], function(dt)
					local list = name == "RenderStepped" and binds[service]
					if list then
						for _, bound in table.clone(list) do
							if bound.live then
								bound.event:fire(dt)
							end
						end
					end
					if name == "Stepped" then
						s:fire(env.time(), dt)
					else
						s:fire(dt)
					end
				end)
			end
			return events[service]
		end)
	end
	-- A Studio Play test by default; a test sets headless.runMode for a Run test.
	method("RunService", "IsRunMode", function()
		return headless.studio == true and headless.runMode == true
	end)
	method("RunService", "UnbindFromRenderStep", function(service, key)
		for i, bound in binds[service] or {} do
			if bound.key == key then
				bound.live = false
				table.remove(binds[service], i)
				return
			end
		end
	end)
	method("RunService", "BindToRenderStep", function(service, key, priority, fn)
		assert(service:IsClient(), "BindToRenderStep requires a client")
		service:UnbindFromRenderStep(key)
		local _ = service.RenderStepped
		local list = binds[service] or {}
		binds[service] = list
		local bound = { key = key, priority = tonumber(priority) or 0, live = true, event = signal() }
		bound.event:Connect(fn)
		local at = #list + 1
		while at > 1 and list[at - 1].priority > bound.priority do
			at -= 1
		end
		table.insert(list, at, bound)
	end)
	-- One set of collision groups, shared by PhysicsService and the workspace.
	-- Roblox supports 32 groups, Default included.
	local groups, blocked = { Default = 0 }, {}
	local function server(service, name)
		if service.Parent ~= game then
			error(name .. " cannot be called from a client", 3)
		end
	end
	local function register(_, name)
		assert(type(name) == "string" and #name > 0 and not groups[name], "Invalid or duplicate collision group")
		local used = {}
		for _, i in groups do
			used[i] = true
		end
		local free = 0
		while used[free] do
			free += 1
		end
		assert(free < 32, "Collision group limit reached")
		groups[name] = free
	end
	local function registered(_, name)
		return groups[name] ~= nil
	end
	local function list()
		local rows = {}
		for key, index in groups do
			local mask = 0
			for other, bit in groups do
				if blocked[key] and blocked[key][other] then
					mask += 2 ^ bit
				end
			end
			-- All 32 bits but the blocked groups', as a signed integer.
			table.insert(rows, { name = key, mask = bit32.bnot(mask) - 2 ^ 32 * bit32.extract(bit32.bnot(mask), 31), index = index })
		end
		table.sort(rows, function(a, b)
			return a.index < b.index
		end)
		for _, row in rows do
			row.index = nil
		end
		return rows
	end
	local function setCollidable(_, a, b, value)
		assert(groups[a] and groups[b] and type(value) == "boolean", "Invalid collision groups or flag")
		blocked[a] = blocked[a] or {}
		blocked[b] = blocked[b] or {}
		blocked[a][b], blocked[b][a] = not value, not value
	end
	local function rename(service, from, to)
		server(service, "RenameCollisionGroup")
		assert(type(from) == "string" and #from > 0 and type(to) == "string" and #to > 0, "Invalid collision group name")
		if not groups[from] or from == to then
			return
		end
		assert(from ~= "Default" and not groups[to], "Invalid or duplicate collision group")
		groups[to], groups[from] = groups[from], nil
		blocked[to], blocked[from] = blocked[from], nil
		for _, row in blocked do
			row[to], row[from] = row[from], nil
		end
	end
	local function unregister(service, name)
		server(service, "UnregisterCollisionGroup")
		assert(name ~= "Default", "Cannot unregister the Default collision group")
		if groups[name] then
			groups[name], blocked[name] = nil, nil
			for _, row in blocked do
				row[name] = nil
			end
		end
	end
	for _, class in { "PhysicsService", "Workspace" } do
		method(class, "RegisterCollisionGroup", register)
		method(class, "IsCollisionGroupRegistered", registered)
		method(class, "GetRegisteredCollisionGroups", list)
		method(class, "CollisionGroupSetCollidable", setCollidable)
		method(class, "RenameCollisionGroup", rename)
		method(class, "UnregisterCollisionGroup", unregister)
		method(class, "GetMaxCollisionGroups", function()
			return 32
		end)
		method(class, "CollisionGroupsAreCollidable", function(_, a, b)
			return host.collidable(a, b)
		end)
	end
	function host.collidable(a, b)
		return not (blocked[a] and blocked[a][b])
	end
	host.collisionGroups = { ids = groups, list = list, register = register, unregister = unregister }
	-- A group's bit and the bits of the groups it collides with, for the dynamics
	-- world. An unregistered name counts as Default.
	function host.groupBits(name)
		local index = groups[name]
		if index == nil then
			name, index = "Default", groups.Default or 0
		end
		local mask = 0
		for other, bit in groups do
			if not (blocked[name] and blocked[name][other]) then
				mask += 2 ^ bit
			end
		end
		return 2 ^ index, mask
	end
	method("BasePart", "CanCollideWith", function(a, b)
		return a.CanCollide and b.CanCollide and host.collidable(host.groupOf(a), host.groupOf(b))
	end)
	method("BasePart", "CanSetNetworkOwnership", function(p)
		if not p:FindFirstAncestorOfClass("Workspace") then
			return false, "Can only call Network Ownership API on a part that is descendent of Workspace"
		end
		if host.isGrounded(p) then
			return false, "Network Ownership API cannot be called on Anchored parts or parts welded to Anchored parts."
		end
		return true
	end)
	method("BasePart", "GetPivot", function(p)
		return p.CFrame * p.PivotOffset
	end)
	method("BasePart", "PivotTo", function(p, cf)
		p.CFrame = cf * p.PivotOffset:Inverse()
	end)
	-- Groups come from headless.groups, keyed by group ID: Name, Description, Owner,
	-- EmblemId, Roles ({Name, Rank, Id?}) and members, a map from user ID to a rank or
	-- a list of ranks. An older headless.ranks["userId:groupId"] rank still works.
	-- Lookups yield one frame and are not cached.
	local function ranksIn(userId, groupId)
		local group = (headless.groups or {})[groupId]
		local held = if group then (group.members or {})[userId] else (headless.ranks or {})[userId .. ":" .. groupId]
		local list = if type(held) == "table" then table.clone(held) elseif held then { held } else {}
		table.sort(list, function(a, b)
			return a > b
		end)
		return list, group
	end
	local function role(group, rank)
		for _, r in if group then group.Roles or {} else {} do
			if r.Rank == rank then
				return { Id = r.Id or rank, Name = r.Name, Rank = rank }
			end
		end
		return { Id = rank, Name = if rank == 255 then "Owner" elseif rank > 0 then "Member" else "Guest", Rank = rank }
	end
	local function topRank(userId, groupId)
		return ranksIn(userId, groupId)[1] or 0
	end
	method("Player", "GetRankInGroup", function(p, id)
		return topRank(p.UserId, id)
	end)
	method("Player", "IsInGroup", function(p, id)
		return topRank(p.UserId, id) > 0
	end)
	method("Player", "GetRankInGroupAsync", function(p, id)
		env.task.wait()
		return topRank(p.UserId, id)
	end)
	method("Player", "IsInGroupAsync", function(p, id)
		env.task.wait()
		return topRank(p.UserId, id) > 0
	end)
	method("Player", "GetRoleInGroupAsync", function(p, id)
		local list, group = ranksIn(p.UserId, id)
		env.task.wait()
		return role(group, list[1] or 0).Name
	end)
	local function groupInfo(id)
		local group = (headless.groups or {})[id]
		if not group then
			host.limit("missingGroup")
			error("Missing group fixture " .. tostring(id), 3)
		end
		local roles = {}
		for _, r in group.Roles or {} do
			table.insert(roles, { Name = r.Name, Rank = r.Rank })
		end
		table.sort(roles, function(a, b)
			return a.Rank < b.Rank
		end)
		return {
			Name = group.Name or "",
			Id = id,
			Owner = if group.Owner then table.clone(group.Owner) else nil,
			EmblemUrl = "http://www.roblox.com/asset/?id=" .. tostring(group.EmblemId or 0),
			Description = group.Description or "",
			Roles = roles,
		}
	end
	method("GroupService", "GetGroupInfoAsync", function(_, id)
		local info = groupInfo(id)
		env.task.wait()
		return info
	end)
	method("GroupService", "GetGroupsAsync", function(_, userId)
		userId = host.userIdOf(userId)
		env.task.wait()
		local ids, list = {}, {}
		for id, group in headless.groups or {} do
			if (group.members or {})[userId] and topRank(userId, id) > 0 then
				table.insert(ids, id)
			end
		end
		table.sort(ids)
		for _, id in ids do
			local group = headless.groups[id]
			local rank = topRank(userId, id)
			table.insert(list, {
				Name = group.Name or "",
				Id = id,
				EmblemUrl = "http://www.roblox.com/asset/?id=" .. tostring(group.EmblemId or 0),
				EmblemId = group.EmblemId or 0,
				Rank = rank,
				Role = role(group, rank).Name,
				IsPrimary = group.primary == userId,
				IsInClan = false,
			})
		end
		return list
	end)
	method("GroupService", "GetRolesInGroupAsync", function(_, userId, id)
		userId = host.userIdOf(userId)
		local list, group = ranksIn(userId, id)
		env.task.wait()
		local roles = {}
		for _, rank in list do
			if rank > 0 then
				table.insert(roles, role(group, rank))
			end
		end
		return { IsMember = #roles > 0, Roles = roles }
	end)
	-- StandardPages hold a snapshot of their entries, a fixed number a page.
	local standard = {}
	local function standardPages(entries, size)
		local pages = Instance.new("StandardPages")
		pages.IsFinished = #entries <= size
		standard[pages] = { entries = entries, first = 1, size = size }
		return pages
	end
	method("StandardPages", "GetCurrentPage", function(pages)
		local p, list = standard[pages], {}
		for i = if p then p.first else 1, if p then math.min(p.first + p.size - 1, #p.entries) else 0 do
			table.insert(list, table.clone(p.entries[i]))
		end
		return list
	end)
	method("StandardPages", "AdvanceToNextPageAsync", function(pages)
		local p = standard[pages]
		if not p or p.first + p.size > #p.entries then
			error("No pages to advance to", 2)
		end
		env.task.wait()
		p.first += p.size
		pages.IsFinished = p.first + p.size > #p.entries
	end)
	host.standardPages = standardPages
	-- Allies and enemies are the group IDs a group fixture lists under Allies and
	-- Enemies, both ways, as group info tables in group ID order, 50 a page. Related
	-- groups without a fixture are left out.
	local function related(id, key)
		groupInfo(id)
		env.task.wait()
		local ids, seen = {}, {}
		local function add(other)
			other = tonumber(other)
			if other and other ~= id and not seen[other] and (headless.groups or {})[other] then
				seen[other] = true
				table.insert(ids, other)
			end
		end
		for _, other in headless.groups[id][key] or {} do
			add(other)
		end
		for other, group in headless.groups do
			if table.find(group[key] or {}, id) then
				add(other)
			end
		end
		table.sort(ids)
		local list = {}
		for _, other in ids do
			table.insert(list, groupInfo(other))
		end
		return standardPages(list, 50)
	end
	method("GroupService", "GetAlliesAsync", function(_, id)
		return related(id, "Allies")
	end)
	method("GroupService", "GetEnemiesAsync", function(_, id)
		return related(id, "Enemies")
	end)
	local function clientRoot(service)
		local root = service:FindFirstAncestorOfClass("DataModel")
		return if root ~= nil and root ~= game then root else nil
	end
	-- Join prompts run on a client, yield one frame and are appended to
	-- headless.groupPrompts. headless.groupJoin answers: true joins at the group's
	-- lowest role above guest, false or nil closes the prompt, and a function(player,
	-- groupId) returns either or a GroupMembershipStatus. Members get AlreadyMember.
	headless.groupPrompts = {}
	method("GroupService", "PromptJoinAsync", function(service, id)
		local root = clientRoot(service)
		if not root then
			error("PromptJoinAsync can only be called from the client", 2)
		end
		local group = (headless.groups or {})[id]
		if not group then
			host.limit("missingGroup")
			error("Missing group fixture " .. tostring(id), 2)
		end
		local me = root:GetService("Players").LocalPlayer
		local player = host.original(me) or me
		table.insert(headless.groupPrompts, { player = player, groupId = id })
		env.task.wait()
		if topRank(player.UserId, id) > 0 then
			return Enum.GroupMembershipStatus.AlreadyMember
		end
		local rule = headless.groupJoin
		local answer = if type(rule) == "function" then rule(player, id) else rule
		if answer == true then
			answer = Enum.GroupMembershipStatus.Joined
		end
		if answer ~= Enum.GroupMembershipStatus.Joined then
			return if typeof(answer) == "EnumItem" then answer else Enum.GroupMembershipStatus.None
		end
		local lowest
		for _, r in group.Roles or {} do
			if r.Rank > 0 and (not lowest or r.Rank < lowest) then
				lowest = r.Rank
			end
		end
		group.members = group.members or {}
		group.members[player.UserId] = lowest or 1
		return answer
	end)
	-- Player segments come from headless.playerSegments[userId]: the buckets a test
	-- sets, Unknown for the rest. A player without one has HasData false and is asked
	-- again next time; a fetched answer is cached for the session. Server only.
	local SEGMENTS = {
		ActivePayerStatus = Enum.ActivePayerStatus,
		WhenUserFirstPlayed = Enum.WhenUserFirstPlayed,
		PlatformSpenderStatus = Enum.PlayerPlatformSpenderStatus,
		ExperienceActivationStatus = Enum.ExperienceActivationStatus,
		EngagementLevel = Enum.EngagementLevel,
		PlatformActivationStatus = Enum.PlayerPlatformActivationStatus,
		UserNewReturningStatus = Enum.UserNewReturningStatus,
		UserAcquisitionSource = Enum.UserAcquisitionSource,
	}
	local segments = {}
	method("AnalyticsService", "GetPlayerSegmentsAsync", function(service, player)
		if clientRoot(service) then
			error("GetPlayerSegmentsAsync can only be called from the server", 2)
		elseif typeof(player) ~= "Instance" or not player:IsA("Player") then
			error("GetPlayerSegmentsAsync expects a Player", 2)
		end
		local result = segments[player]
		if not result then
			env.task.wait()
			local fixture = (headless.playerSegments or {})[player.UserId]
			result = { HasData = fixture ~= nil }
			for key, enum in SEGMENTS do
				result[key] = if fixture and fixture[key] ~= nil then fixture[key] else enum.Unknown
			end
			segments[player] = if fixture then result else nil
		end
		return table.clone(result)
	end)
	-- Player camera and movement settings start from StarterPlayer's when the player
	-- joins, and CharacterAppearanceId from the UserId. A zoom limit set past the other
	-- limit takes the other limit's value.
	do
		local derive, expect = host.derivedProps.derive, host.derivedProps.expect
		local starter = game:GetService("StarterPlayer")
		local FROM_STARTER = {
			CameraMode = "CameraMode",
			CameraMinZoomDistance = "CameraMinZoomDistance",
			CameraMaxZoomDistance = "CameraMaxZoomDistance",
			DevCameraOcclusionMode = "DevCameraOcclusionMode",
			DevComputerCameraMode = "DevComputerCameraMovementMode",
			DevComputerMovementMode = "DevComputerMovementMode",
			DevTouchCameraMode = "DevTouchCameraMovementMode",
			DevTouchMovementMode = "DevTouchMovementMode",
			DevEnableMouseLock = "EnableMouseLockOption",
			AutoJumpEnabled = "AutoJumpEnabled",
			HealthDisplayDistance = "HealthDisplayDistance",
			NameDisplayDistance = "NameDisplayDistance",
			CanLoadCharacterAppearance = "LoadCharacterAppearance",
		}
		local function settle(player)
			for key, source in FROM_STARTER do
				host.rawSet(player, key, starter[source])
			end
			host.rawSet(player, "CharacterAppearanceId", player.UserId)
		end
		local function reader(key, fallback)
			return function(player)
				local ok, v = pcall(host.rawGet, player, key)
				return if ok then v else fallback(player)
			end
		end
		local function typed(kind)
			return function(key)
				return function(_, v)
					expect(key, kind, v)
				end
			end
		end
		local number, boolean = typed("number"), typed("boolean")
		-- Enum settings take an item, or its name or value, as in Roblox.
		local function enum(key, enumType)
			return function(player, v)
				if typeof(v) == "EnumItem" and v.EnumType == enumType then
					return nil
				end
				local item = if type(v) == "string" then enumType:FromName(v)
					elseif type(v) == "number" then enumType:FromValue(v)
					else nil
				if not item then
					error(`Unable to assign property {key}. Invalid value {tostring(v)} for enum {(tostring(enumType):gsub("^Enum%.", ""))}`, 0)
				end
				player[key] = item
				return true
			end
		end
		local entries = {}
		for key, source in FROM_STARTER do
			local value = starter[source]
			local check = if type(value) == "boolean" then boolean(key)
				elseif type(value) == "number" then number(key)
				else enum(key, value.EnumType)
			entries[key] = {
				reader(key, function()
					return starter[source]
				end),
				check,
			}
		end
		entries.CameraMaxZoomDistance[2] = function(player, v)
			expect("CameraMaxZoomDistance", "number", v)
			local least = player.CameraMinZoomDistance
			if v < least then
				player.CameraMaxZoomDistance = least
				return true
			end
			return nil
		end
		entries.CameraMinZoomDistance[2] = function(player, v)
			expect("CameraMinZoomDistance", "number", v)
			local most = player.CameraMaxZoomDistance
			if v > most then
				player.CameraMinZoomDistance = most
				return true
			end
			return nil
		end
		entries.CharacterAppearanceId = {
			reader("CharacterAppearanceId", function(player)
				return player.UserId
			end),
			number("CharacterAppearanceId"),
		}
		derive("Player", entries)

		-- Presence is Loading from the join until the player's client has loaded, then
		-- Connected. A player without a client is Connected on the next frame, as a
		-- device that does not report loading is. Account details come from
		-- headless.users[userId]. DeviceTrustLevel stays Pending in Studio, as in
		-- Roblox, and on other players' clients.
		local Presence = Enum.PlayerPresence
		local passed = {}
		local function account(player)
			return (headless.users or {})[(host.original(player) or player).UserId] or {}
		end
		local function connect(player)
			local ok, now = pcall(host.rawGet, player, "Presence")
			if not ok or now == Presence.Connected or player.Parent == nil then
				return
			end
			local list = { player }
			for _, copy in host.replicas(player) do
				table.insert(list, copy)
			end
			for _, p in list do
				host.rawSet(p, "Presence", Presence.Connected)
				host.event(p, "Presence"):fire()
				host.event(p, "Changed"):fire("Presence")
			end
		end
		host.playerLoaded = connect
		derive("Player", {
			Presence = {
				reader("Presence", function()
					return Presence.Connected
				end),
			},
			AccountAge = {
				function(player)
					return account(player).AccountAge or 0
				end,
			},
			FollowUserId = {
				function(player)
					return account(player).FollowUserId or 0
				end,
			},
			HasVerifiedBadge = {
				reader("HasVerifiedBadge", function(player)
					return account(player).HasVerifiedBadge == true
				end),
				boolean("HasVerifiedBadge"),
			},
			AgeChecked = {
				function(player)
					local id = (host.original(player) or player).UserId
					return if account(player).AgeChecked or passed[id] then Enum.AgeCheckStatus.Checked else Enum.AgeCheckStatus.Unchecked
				end,
			},
			DeviceTrustLevel = {
				function(player)
					local local_ = player.Parent and player.Parent:IsA("Players") and player.Parent.LocalPlayer
					local level = account(player).DeviceTrustLevel
					local checked = host.trustChecked(host.original(player) or player)
					if headless.studio or not checked or (local_ ~= nil and local_ ~= player) or typeof(level) ~= "EnumItem" then
						return Enum.PlayerDeviceTrustLevel.Pending
					end
					return level
				end,
			},
			-- Set by streaming integrity in clients.luau, for the player and its copies.
			GameplayPaused = {
				function(player)
					return host.gameplayPaused ~= nil and host.gameplayPaused[host.original(player) or player] ~= nil
				end,
			},
			FrustumStreaming = {
				reader("FrustumStreaming", function()
					return Enum.FrustumStreamingMode.Default
				end),
				enum("FrustumStreaming", Enum.FrustumStreamingMode),
			},
		})
		-- PromptAgeCheck shows the prompt on the player's client and appends the UserId
		-- to headless.ageCheckPrompts. On the next frame the player passes when
		-- headless.ageChecks[userId] is true, and AgeChecked becomes Checked on the
		-- server and every client. Calls while a prompt is open are ignored, standing in
		-- for Roblox's undocumented cooldown.
		headless.ageCheckPrompts = {}
		local prompting = {}
		local function localOnly(player, name)
			local world = player:FindFirstAncestorOfClass("DataModel")
			if world and world ~= game and world:GetService("Players").LocalPlayer ~= player then
				error(`{name} can only target the LocalPlayer from a LocalScript`, 3)
			end
		end
		method("Player", "PromptAgeCheck", function(player)
			localOnly(player, "PromptAgeCheck")
			local original = host.original(player) or player
			local id = original.UserId
			if prompting[id] or account(original).AgeChecked or passed[id] then
				return
			end
			prompting[id] = true
			table.insert(headless.ageCheckPrompts, id)
			env.task.defer(function()
				prompting[id] = nil
				if (headless.ageChecks or {})[id] == true and original.Parent then
					passed[id] = true
					local list = { original }
					for _, copy in host.replicas(original) do
						table.insert(list, copy)
					end
					for _, p in list do
						host.event(p, "AgeChecked"):fire()
						host.event(p, "Changed"):fire("AgeChecked")
					end
				end
			end)
		end)
		-- GetCameraState needs Workspace.AuthorityMode Server. The server reads the
		-- player's client camera, replicated without delay; a player without a client
		-- reports a default camera at the origin.
		method("Player", "GetCameraState", function(player)
			if game:GetService("Workspace").AuthorityMode ~= Enum.AuthorityMode.Server then
				error("GetCameraState requires Server Authority", 2)
			end
			localOnly(player, "GetCameraState")
			local world = player:FindFirstAncestorOfClass("DataModel")
			local cam
			if world and world ~= game then
				cam = world:GetService("Workspace").CurrentCamera
			else
				local copy = host.clientCopy(player, player)
				local client = copy and copy:FindFirstAncestorOfClass("DataModel")
				cam = client and client:GetService("Workspace").CurrentCamera
			end
			if not cam then
				return { CFrame = CFrame.identity, FieldOfView = 70, ViewportSize = headless.viewport or Vector2.new(1280, 720) }
			end
			return { CFrame = cam.CFrame, FieldOfView = cam.FieldOfView, ViewportSize = cam.ViewportSize }
		end)
		for _, player in game:GetService("Players"):GetPlayers() do
			settle(player)
			host.rawSet(player, "Presence", Presence.Connected)
		end
		host.playerJoining = function(player)
			settle(player)
			host.rawSet(player, "Presence", Presence.Loading)
			if not host.playing or host.noClients then
				env.task.defer(connect, player)
			end
		end
	end
	-- Verification comes from headless.verified[userId], the highest VerifiedLevel the
	-- user meets. Server only, and always false in Studio, as in Roblox.
	method("Player", "IsVerified", function(player, level)
		if clientRoot(player) then
			error("IsVerified can only be called from the server", 2)
		end
		local Level = Enum.VerifiedLevel
		local asked = if level == nil
			then Level.Low
			elseif type(level) == "string" then Level:FromName(level)
			elseif type(level) == "number" then Level:FromValue(level)
			elseif typeof(level) == "EnumItem" and level.EnumType == Level then level
			else nil
		if not asked then
			error(`Unable to cast {typeof(level)} to VerifiedLevel`, 2)
		end
		if headless.studio then
			return false
		end
		local met = (headless.verified or {})[player.UserId]
		return typeof(met) == "EnumItem" and met.EnumType == Level and met.Value >= asked.Value
	end)
	-- Profile configurations come from headless.profiles[userId], with
	-- BackgroundAssetId and FrameAssetId when the user set them. Server only.
	method("Players", "GetProfileConfigurationFromUserIdAsync", function(service, userId)
		if clientRoot(service) then
			error("GetProfileConfigurationFromUserIdAsync can only be called from the server", 2)
		end
		local id = host.userIdOf(userId)
		if type(id) ~= "number" or id % 1 ~= 0 then
			error(`Unable to cast {typeof(userId)} to int64`, 2)
		end
		env.task.wait()
		local profile = (headless.profiles or {})[id]
		local result = {}
		for _, key in { "BackgroundAssetId", "FrameAssetId" } do
			if type(profile) == "table" and profile[key] ~= nil then
				result[key] = profile[key]
			end
		end
		return result
	end)
	-- Brand projects come from headless.brandProjects[brandProjectId]: a boolean, or
	-- a function(player) returning one. Server only.
	method("PolicyService", "CanViewBrandProjectAsync", function(service, player, id)
		if clientRoot(service) then
			error("CanViewBrandProjectAsync can only be called from the server", 2)
		elseif typeof(player) ~= "Instance" or not player:IsA("Player") then
			error("CanViewBrandProjectAsync expects a Player", 2)
		elseif type(id) ~= "string" then
			error(`Unable to cast {typeof(id)} to string`, 2)
		end
		env.task.wait()
		local rule = (headless.brandProjects or {})[id]
		if rule == nil then
			host.limit("missingBrandProject")
			error("Missing brand project fixture " .. id, 2)
		end
		if type(rule) == "function" then
			return rule(player) == true
		end
		return rule == true
	end)
	-- Player.Team follows Neutral and TeamColor as in Roblox: setting Team sets both,
	-- and setting either one looks up the team with that color. A player is on a
	-- team, for GetPlayers and the team events, when Team is set and Neutral is false.
	local onTeam, syncing = {}, false
	local function findTeam(p, color)
		local teams = (p:FindFirstAncestorOfClass("DataModel") or game):FindService("Teams")
		for _, t in if teams then teams:GetChildren() else {} do
			if t:IsA("Team") and t.TeamColor == color then
				return t
			end
		end
		return nil
	end
	local function teamChanged(p, team)
		local before = onTeam[p]
		if team ~= before then
			onTeam[p] = team
			if before then
				before.PlayerRemoved:fire(p)
			end
			if team then
				team.PlayerAdded:fire(p)
			end
		end
	end
	local function syncTeam(key)
		return function(p)
			if syncing or p.ClassName ~= "Player" then
				return
			end
			syncing = true
			local ok, err = pcall(function()
				if key == "Team" then
					local team = p.Team
					if team and p.TeamColor ~= team.TeamColor then
						p.TeamColor = team.TeamColor
					end
					if p.Neutral ~= (team == nil) then
						p.Neutral = team == nil
					end
				else
					local team = if p.Neutral then nil else findTeam(p, p.TeamColor)
					if p.Team ~= team then
						p.Team = team
					end
				end
			end)
			syncing = false
			assert(ok, err)
			teamChanged(p, if p.Neutral then nil else p.Team)
		end
	end
	for _, key in { "Team", "Neutral", "TeamColor" } do
		host.afterWrite[key] = syncTeam(key)
	end
	-- A leaving player drops off its team on the server and on every client copy.
	function host.leaveTeam(player)
		for _, p in { player, table.unpack(host.replicas(player)) } do
			teamChanged(p, nil)
		end
	end
	-- A joining player goes to the auto-assignable team with the fewest players, or stays neutral.
	function host.assignTeam(player)
		local teams = game:FindService("Teams")
		local best, count
		for _, t in if teams then teams:GetChildren() else {} do
			if t:IsA("Team") and t.AutoAssignable then
				local n = #t:GetPlayers()
				if not best or n < count then
					best, count = t, n
				end
			end
		end
		if best then
			player.Team = best
		end
	end
	-- The starting roster joins before these services exist.
	for _, p in game:GetService("Players"):GetPlayers() do
		host.assignTeam(p)
	end
	method("Teams", "GetTeams", function(teams)
		local list = {}
		for _, t in teams:GetChildren() do
			if t:IsA("Team") then
				table.insert(list, t)
			end
		end
		return list
	end)
	method("Team", "GetPlayers", function(team)
		local list = {}
		local root = team:FindFirstAncestorOfClass("DataModel") or game
		for _, p in root:GetService("Players"):GetPlayers() do
			if not p.Neutral and p.Team == team then
				table.insert(list, p)
			end
		end
		return list
	end)
	for _, key in { "PlayerAdded", "PlayerRemoved" } do
		property("Team", key, function(o)
			return host.event(o, key)
		end)
	end
	-- A kicked player leaves on the next resumption point, the way a leave does.
	-- Each kick records the message the user would see, or nil for the default notice.
	headless.kicks = {}
	local kicking = {}
	method("Player", "Kick", function(p, message)
		if type(message) == "number" then
			message = tostring(message)
		end
		assert(message == nil or type(message) == "string", "Unable to cast value to std::string")
		local server = host.original(p)
		if server then
			assert(p == p.Parent.LocalPlayer, "Cannot kick a non-local Player from a LocalScript")
			p = server
		elseif message and #message > 500 then
			message = nil
		end
		local players = game:GetService("Players")
		if p.Parent ~= players or kicking[p] then
			return
		end
		kicking[p] = true
		table.insert(headless.kicks, { player = p, userId = p.UserId, message = message })
		env.task.defer(function()
			kicking[p] = nil
			if p.Parent == players then
				headless.leave(p)
			end
		end)
	end)
	-- Bans live in headless.banHistory[userId], a list of history items in
	-- BanHistoryPages form that a test can seed. A user is banned while the
	-- latest item for the universe (PlaceId -1) or this place is a ban that has
	-- not run out. Banned players leave on the next resumption point and
	-- headless.join refuses them.
	headless.banHistory = {}
	do
		local function banningEnabled(players, name)
			if players.Parent ~= game then
				error(name .. " can only be called from the server", 3)
			end
			if not players.BanningEnabled then
				error(name .. " requires Players.BanningEnabled", 3)
			end
		end
		local function ids(config, name)
			if type(config) ~= "table" then
				error(`{name} expects a config table`, 3)
			end
			local list = config.UserIds
			if type(list) ~= "table" or #list == 0 or #list > 50 then
				error(`{name}: UserIds must be an array of 1 to 50 user IDs`, 3)
			end
			for _, id in list do
				if type(id) ~= "number" or id <= 0 or id % 1 ~= 0 then
					error(`{name}: {tostring(id)} is not a valid user ID`, 3)
				end
			end
			if config.ApplyToUniverse ~= nil and type(config.ApplyToUniverse) ~= "boolean" then
				error(`{name}: ApplyToUniverse must be a boolean`, 3)
			end
			return list
		end
		local function startOf(item)
			local ok, date = pcall(env.DateTime.fromIsoDate, item.StartTime or "")
			return if ok and date then date.UnixTimestampMillis / 1000 else 0
		end
		local function banned(userId)
			local now = env.DateTime.now().UnixTimestampMillis / 1000
			local latest = {}
			for _, item in headless.banHistory[userId] or {} do
				if item.PlaceId == -1 or item.PlaceId == game.PlaceId then
					latest[item.PlaceId] = item
				end
			end
			for _, item in latest do
				if item.Ban and (item.Duration == -1 or startOf(item) + item.Duration > now) then
					return item
				end
			end
			return nil
		end
		host.refused = banned
		local function record(userId, item)
			headless.banHistory[userId] = headless.banHistory[userId] or {}
			item.StartTime = env.DateTime.now():ToIsoDate()
			table.insert(headless.banHistory[userId], item)
		end
		method("Players", "BanAsync", function(players, config)
			banningEnabled(players, "BanAsync")
			local list = ids(config, "BanAsync")
			local duration = config.Duration
			if type(duration) ~= "number" or duration % 1 ~= 0 or (duration <= 0 and duration ~= -1) then
				error("BanAsync: Duration must be -1 or a positive number of seconds", 2)
			end
			for name, limit in { DisplayReason = 400, PrivateReason = 1000 } do
				local s = config[name]
				if type(s) ~= "string" or utf8.len(s) == nil or utf8.len(s) > limit then
					error(`BanAsync: {name} must be a string of at most {limit} characters`, 2)
				end
			end
			for _, name in { "ExcludeAltAccounts", "ApplyDeviceBlock" } do
				if config[name] ~= nil and type(config[name]) ~= "boolean" then
					error(`BanAsync: {name} must be a boolean`, 2)
				end
			end
			env.task.wait()
			for _, id in list do
				record(id, {
					Ban = true,
					Duration = duration,
					DisplayReason = config.DisplayReason,
					PrivateReason = config.PrivateReason,
					PlaceId = if config.ApplyToUniverse == false then game.PlaceId else -1,
				})
				local p = players:GetPlayerByUserId(id)
				if p then
					env.task.defer(function()
						if p.Parent == players then
							headless.leave(p)
						end
					end)
				end
			end
		end)
		method("Players", "UnbanAsync", function(players, config)
			banningEnabled(players, "UnbanAsync")
			local list = ids(config, "UnbanAsync")
			env.task.wait()
			for _, id in list do
				record(id, {
					Ban = false,
					Duration = 0,
					DisplayReason = "",
					PrivateReason = "",
					PlaceId = if config.ApplyToUniverse == false then game.PlaceId else -1,
				})
			end
		end)
		-- One page, oldest first; Roblox documents neither the page size nor the order.
		local histories = {}
		method("Players", "GetBanHistoryAsync", function(players, userId)
			userId = host.userIdOf(userId)
			banningEnabled(players, "GetBanHistoryAsync")
			if type(userId) ~= "number" then
				error(`Unable to cast {typeof(userId)} to int64`, 2)
			end
			if headless.studio then
				error("GetBanHistoryAsync is not available in Studio", 2)
			end
			env.task.wait()
			local items = {}
			for i, item in headless.banHistory[userId] or {} do
				items[i] = table.clone(item)
			end
			local pages = Instance.new("BanHistoryPages")
			pages.IsFinished = true
			histories[pages] = items
			return pages
		end)
		method("BanHistoryPages", "GetCurrentPage", function(pages)
			local list = {}
			for i, item in histories[pages] or {} do
				list[i] = table.clone(item)
			end
			return list
		end)
		method("BanHistoryPages", "AdvanceToNextPageAsync", function()
			error("No pages to advance to", 2)
		end)
	end
	-- A tool is equipped while its parent is a character: a model with a Humanoid.
	-- Moving it in or out fires Equipped or Unequipped on that side, unless it
	-- requires a handle and has none.
	local function holder(tool)
		local m = tool.Parent
		return if m and m:IsA("Model") then m:FindFirstChildOfClass("Humanoid") else nil
	end
	local function usable(tool)
		return not tool.RequiresHandle or tool:FindFirstChild("Handle") ~= nil
	end
	local function playerOf(character)
		local root = character:FindFirstAncestorOfClass("DataModel")
		return if root then root:GetService("Players"):GetPlayerFromCharacter(character) else nil
	end
	-- Equipping a tool with a Handle welds it to the character's right hand, as
	-- Roblox does: a Weld named RightGrip in the RightHand, or an R6 rig's Right
	-- Arm, with Part0 the hand, Part1 the Handle, C0 the hand's RightGripAttachment
	-- and C1 the tool's Grip, which it follows. Unequipping removes it. The side
	-- that owns the tool makes the weld, so a client's copy of a server tool gets
	-- the server's weld by replication.
	do
		local grips = {}
		function host.toolGrip(tool, character)
			local weld = grips[tool]
			if weld then
				grips[tool] = nil
				weld:Destroy()
			end
			if not character or host.original(tool) then
				return
			end
			local hand = character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
			local handle = tool:FindFirstChild("Handle")
			if not (hand and hand:IsA("BasePart") and handle and handle:IsA("BasePart")) then
				return
			end
			local attachment = hand:FindFirstChild("RightGripAttachment")
			weld = Instance.new("Weld")
			weld.Name = "RightGrip"
			weld.C0 = if attachment and attachment:IsA("Attachment")
				then attachment.CFrame
				else CFrame.new(0, -hand.Size.Y / 2, 0) * CFrame.Angles(-math.pi / 2, 0, 0)
			weld.C1 = tool.Grip
			weld.Part0, weld.Part1 = hand, handle
			weld.Parent = hand
			grips[tool] = weld
			host.placeJoints(character)
		end
		host.afterWrite.Grip = function(tool)
			local weld = grips[tool]
			if weld and weld.Parent and weld.C1 ~= tool.Grip then
				weld.C1 = tool.Grip
				host.placeJoints(weld.Parent.Parent)
			end
		end
	end
	host.afterWrite.Parent = function(tool, parent, old)
		if not tool:IsA("Tool") then
			return
		end
		-- ContextActionService reports Tool children added to or removed from the
		-- local player's character.
		local world = tool:FindFirstAncestorOfClass("DataModel") or (old and old:FindFirstAncestorOfClass("DataModel"))
		local me = world and world:GetService("Players").LocalPlayer
		local character = me and me.Character
		if character and parent ~= old and (parent == character or old == character) then
			local cas = world:GetService("ContextActionService")
			if old == character then
				cas.LocalToolUnequipped:fire(tool)
			end
			if parent == character then
				cas.LocalToolEquipped:fire(tool)
			end
		end
		-- A client moves its own tools between its Backpack and character, and drops
		-- an equipped tool whose CanBeDropped is true into the Workspace, and the
		-- server takes each move, as Roblox's default backpack relies on. Other
		-- client writes to a tool's Parent stay on that client.
		local original = me and parent ~= old and host.original(tool)
		if original then
			local function own(o)
				return o ~= nil and (o == character or (o:IsA("Backpack") and o.Parent == me))
			end
			local drop = old == character and parent == world:GetService("Workspace") and tool.CanBeDropped
			local target = (own(old) and (own(parent) or drop)) and host.original(parent)
			if target and original.Parent ~= target then
				original.Parent = target
			end
		end
		if not usable(tool) then
			return
		end
		local was = old and old:IsA("Model") and old:FindFirstChildOfClass("Humanoid")
		local now = holder(tool)
		if was and parent ~= old then
			host.toolGrip(tool, nil)
			tool.Unequipped:fire()
		end
		if now and parent ~= old then
			host.toolGrip(tool, parent)
			local player = playerOf(parent)
			local mine = player and host.original(tool) and player == player.Parent.LocalPlayer
			tool.Equipped:fire(if mine then player:GetMouse() else nil)
		end
	end
	method("ContextActionService", "GetCurrentLocalToolIcon", function(cas)
		local me = cas.Parent and cas.Parent:GetService("Players").LocalPlayer
		local character = me and me.Character
		local tool = character and character:FindFirstChildOfClass("Tool")
		return if tool then tool.TextureId else nil
	end)
	method("Humanoid", "UnequipTools", function(h)
		local character = h.Parent
		local player = character and playerOf(character)
		if not player then
			return
		end
		for _, tool in character:GetChildren() do
			if tool:IsA("Tool") then
				local backpack = player:FindFirstChildOfClass("Backpack")
				if not backpack then
					backpack = Instance.new("Backpack")
					backpack.Parent = player
				end
				tool.Parent = backpack
			end
		end
	end)
	-- A character with no player has no backpack, so its other tools are removed.
	method("Humanoid", "EquipTool", function(h, tool)
		local character = h.Parent
		if typeof(tool) ~= "Instance" or not tool:IsA("Tool") or not character or tool.Parent == character then
			return
		end
		h:UnequipTools()
		for _, other in character:GetChildren() do
			if other:IsA("Tool") then
				other.Parent = nil
			end
		end
		tool.Parent = character
	end)
	-- Activation fires on the side that calls it. A client's activation also reaches the server.
	for name, key in { Activate = "Activated", Deactivate = "Deactivated" } do
		method("Tool", name, function(tool)
			if not tool.Enabled or not holder(tool) or not usable(tool) then
				return
			end
			tool[key]:fire()
			local original = host.original(tool)
			if original and original.Enabled and holder(original) then
				original[key]:fire()
			end
		end)
	end
	-- Users are the players in the session and headless.users, keyed by user ID:
	-- {Name, DisplayName}. Friendships come from headless.friends, a list
	-- of friend IDs per user ID or an older ["userId:friendId"] = true entry, and
	-- go both ways. Friends who are not users are left out, as Roblox leaves out
	-- deleted accounts. Lookups yield one frame and append {method, value} to
	-- headless.userLookups.
	headless.userLookups = {}
	local players = game:GetService("Players")
	local function userId(value, n)
		value = host.userIdOf(value)
		if value == nil then
			error(`Argument {n} missing or nil`, 3)
		end
		local id = tonumber(value)
		if id == nil then
			error(`Unable to cast {typeof(value)} to User`, 3)
		end
		return id
	end
	local function lookup(name, value)
		table.insert(headless.userLookups, { method = name, value = value })
		env.task.wait()
	end
	local function user(id)
		local p = players:GetPlayerByUserId(id)
		if p then
			return { Name = p.Name, DisplayName = p.DisplayName }
		end
		local fixture = (headless.users or {})[id]
		if fixture then
			local name = assert(fixture.Name, "headless.users entries need a Name")
			return { Name = name, DisplayName = fixture.DisplayName or name }
		end
		return nil
	end
	local function friendIds(id)
		local ids, seen = {}, {}
		local function add(other)
			other = tonumber(other)
			if other and other ~= id and not seen[other] then
				seen[other] = true
				table.insert(ids, other)
			end
		end
		for key, value in headless.friends or {} do
			if type(key) == "string" and value == true then
				local a, b = key:match("^(%d+):(%d+)$")
				if tonumber(a) == id then
					add(b)
				elseif tonumber(b) == id then
					add(a)
				end
			elseif type(value) == "table" then
				if tonumber(key) == id then
					for _, other in value do
						add(other)
					end
				elseif table.find(value, id) or table.find(value, tostring(id)) then
					add(key)
				end
			end
		end
		table.sort(ids)
		return ids
	end
	method("Players", "GetNameFromUserIdAsync", function(_, value)
		local id = userId(value, 1)
		lookup("GetNameFromUserIdAsync", id)
		local info = user(id)
		if not info then
			error("Players:GetNameFromUserIdAsync() failed: Unknown user", 2)
		end
		return info.Name
	end)
	method("Players", "GetUserIdFromNameAsync", function(_, name)
		if name == nil then
			error("Argument 1 missing or nil", 2)
		end
		name = tostring(name)
		lookup("GetUserIdFromNameAsync", name)
		local wanted = name:lower()
		for _, p in players:GetPlayers() do
			if p.Name:lower() == wanted then
				return p.UserId
			end
		end
		local ids = {}
		for id in headless.users or {} do
			table.insert(ids, id)
		end
		table.sort(ids)
		for _, id in ids do
			local info = user(id)
			if info and info.Name:lower() == wanted then
				return id
			end
		end
		error("Players:GetUserIdFromNameAsync() failed: Unknown user", 2)
	end)
	local THUMBNAILS = { HeadShot = "AvatarHeadShot", AvatarBust = "AvatarBust", AvatarThumbnail = "Avatar" }
	local function enumArg(value, enum, n, enumName)
		if value == nil then
			error(`Argument {n} missing or nil`, 3)
		end
		if typeof(value) == "EnumItem" and value.EnumType == enum then
			return value
		end
		local ok, item = pcall(function()
			return enum[value]
		end)
		if type(value) == "string" and ok and item then
			return item
		elseif type(value) == "number" then
			for _, candidate in enum:GetEnumItems() do
				if candidate.Value == value then
					return candidate
				end
			end
		end
		error(`Unable to cast {typeof(value)} to {enumName}`, 3)
	end
	-- Server authority. Fixed-step bindings run on the virtual clock's 60 Hz steps at
	-- their StepFrequency: BindToAnimation ones before BindToSimulation ones, serial
	-- before parallel, each in priority order. Roblox does not publish which rollout
	-- phase UseFixedSimulation's Default is in, so only Disabled refuses
	-- BindToSimulation. Clients never mispredict: nothing resimulates and Rollback
	-- never fires. Functions bound with BindToSimulation get simulation access
	-- checks (see host.guardCheck in physics.luau).
	do
		local STEPS = { [0] = 1, 2, 4, 6, 12, 60 }
		local fixed = {}
		local function steps(service)
			local state = fixed[service]
			if not state then
				state = { animation = {}, simulation = {} }
				fixed[service] = state
				heartbeat:Connect(function()
					local step = math.round(env.time() * 60)
					for _, kind in { "animation", "simulation" } do
						for _, parallel in { false, true } do
							for _, b in table.clone(state[kind]) do
								if b.parallel == parallel and step % b.every == 0 and b.connection.Connected then
									b.event:fire(b.every / 60)
								end
							end
						end
					end
				end)
			end
			return state
		end
		local function bind(kind, parallel)
			local name = (if kind == "animation" then "BindToAnimation" else "BindToSimulation")
				.. (if parallel then "Parallel" else "")
			return function(service, fn, frequency, priority)
				if type(fn) ~= "function" then
					error(`Unable to cast {typeof(fn)} to function`, 2)
				end
				local every = 1
				if frequency ~= nil then
					local item = enumArg(frequency, Enum.StepFrequency, 2, "StepFrequency")
					every = STEPS[item.Value]
				end
				priority = if priority == nil then 2000 else priority
				if type(priority) ~= "number" or priority % 1 ~= 0 then
					error(`Unable to cast {typeof(priority)} to int`, 2)
				end
				if
					kind == "simulation"
					and game:GetService("Workspace").UseFixedSimulation == Enum.RolloutState.Disabled
				then
					error(`{name} requires Workspace.UseFixedSimulation`, 2)
				end
				if parallel and not host.phases.inActor(fn) then
					error(`Scripts that call {name} must be descendants of an Actor`, 2)
				end
				-- A simulation binding runs its function with simulation access checks.
				local run = fn
				if kind == "simulation" then
					run = function(dt)
						local co = coroutine.running()
						host.simulating[co], host.phases.guarded = true, true
						local ok, err = pcall(fn, dt)
						host.simulating[co] = nil
						if not ok then
							error(err, 0)
						end
					end
				end
				local event = signal()
				local connection = event:Connect(if parallel
					then function(dt)
						host.phases.desynchronize()
						run(dt)
					end
					else run)
				local list = steps(service)[kind]
				local b = { event = event, connection = connection, every = every, priority = priority, parallel = parallel }
				local at = #list + 1
				while at > 1 and list[at - 1].priority > priority do
					at -= 1
				end
				table.insert(list, at, b)
				local disconnect = connection.Disconnect
				function connection:Disconnect()
					disconnect(self)
					local i = table.find(list, b)
					if i then
						table.remove(list, i)
					end
				end
				return connection
			end
		end
		method("RunService", "BindToAnimation", bind("animation", false))
		method("RunService", "BindToAnimationParallel", bind("animation", true))
		method("RunService", "BindToSimulation", bind("simulation", false))
		method("RunService", "BindToSimulationParallel", bind("simulation", true))
		method("RunService", "IsResimulating", function()
			return false
		end)
		property("RunService", "Rollback", function(service)
			return host.event(service, "Rollback")
		end)
		-- Prediction modes are set on a client's own copy of an instance. Automatic
		-- predicts the local character and parts within headless.predictionRadius
		-- studs of its root (64 by default; Roblox's radius changes with the device),
		-- with the parts welded to them, their models and those models' humanoids.
		local modes = {}
		function host.predictionMode(o)
			return modes[o] or Enum.PredictionMode.Automatic
		end
		method("RunService", "SetPredictionMode", function(service, context, mode)
			if not clientRoot(service) then
				error("SetPredictionMode can only be called from the client", 2)
			elseif typeof(context) ~= "Instance" then
				error(`Unable to cast {typeof(context)} to Instance`, 2)
			end
			local item = enumArg(mode, Enum.PredictionMode, 2, "PredictionMode")
			if (modes[context] or Enum.PredictionMode.Automatic) ~= item then
				modes[context] = item
				host.event(context, "PredictionMode"):fire()
			end
		end)
		local function near(part, root, radius)
			for _, p in { part, table.unpack(part:GetConnectedParts(true)) } do
				if (p.Position - root.Position).Magnitude <= radius then
					return true
				end
			end
			return false
		end
		local function automatic(o, character)
			if o:IsA("BasePart") then
				if o:IsDescendantOf(character) then
					return true
				end
				local root = character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
				return root ~= nil and near(o, root, headless.predictionRadius or 64)
			elseif o:IsA("Model") and not o:IsA("WorldRoot") then
				for _, child in o:GetChildren() do
					if child:IsA("BasePart") and automatic(child, character) then
						return true
					end
				end
			elseif o:IsA("Humanoid") then
				return o.Parent ~= nil and o.Parent:IsA("Model") and automatic(o.Parent, character)
			end
			return false
		end
		method("RunService", "GetPredictionStatus", function(service, context)
			if typeof(context) ~= "Instance" then
				error(`Unable to cast {typeof(context)} to Instance`, 2)
			end
			local Status = Enum.PredictionStatus
			if game:GetService("Workspace").AuthorityMode ~= Enum.AuthorityMode.Server then
				return Status.None
			end
			local root = clientRoot(service)
			if not root then
				return Status.Authoritative
			end
			local mode = modes[context] or Enum.PredictionMode.Automatic
			if mode == Enum.PredictionMode.On then
				return Status.Predicted
			elseif mode == Enum.PredictionMode.Off then
				return Status.None
			end
			local character = root:GetService("Players").LocalPlayer.Character
			return if character and automatic(context, character) then Status.Predicted else Status.None
		end)
	end
	-- A user who does not exist gets Roblox's placeholder: user ID 0, not ready.
	method("Players", "GetUserThumbnailAsync", function(_, value, kind, size)
		local id = userId(value, 1)
		kind = enumArg(kind, Enum.ThumbnailType, 2, "ThumbnailType")
		size = enumArg(size, Enum.ThumbnailSize, 3, "ThumbnailSize")
		lookup("GetUserThumbnailAsync", id)
		local w, h = size.Name:match("^Size(%d+)x(%d+)$")
		local known = user(id) ~= nil
		local url = `rbxthumb://type={THUMBNAILS[kind.Name]}&id={if known then id else 0}&w={w}&h={h}`
		return url, known
	end)
	-- FriendPages hold 50 friends a page, by user ID, as a snapshot of the call.
	local friendPages = {}
	method("Players", "GetFriendsAsync", function(_, value)
		local id = userId(value, 1)
		lookup("GetFriendsAsync", id)
		if not user(id) then
			error("FriendPages: Request Failed because HTTP 400", 2)
		end
		local entries = {}
		for _, other in friendIds(id) do
			local info = user(other)
			if info then
				table.insert(entries, {
					Id = other,
					Username = info.Name,
					DisplayName = info.DisplayName,
				})
			end
		end
		local pages = Instance.new("FriendPages")
		pages.IsFinished = #entries <= 50
		friendPages[pages] = { entries = entries, first = 1 }
		return pages
	end)
	method("FriendPages", "GetCurrentPage", function(pages)
		local p, list = friendPages[pages] or { entries = {}, first = 1 }, {}
		for i = p.first, math.min(p.first + 49, #p.entries) do
			table.insert(list, table.clone(p.entries[i]))
		end
		return list
	end)
	method("FriendPages", "AdvanceToNextPageAsync", function(pages)
		local p = friendPages[pages]
		if not p or p.first + 50 > #p.entries then
			error("No pages to advance to", 2)
		end
		env.task.wait()
		p.first += 50
		pages.IsFinished = p.first + 50 > #p.entries
	end)
	-- Roblox caches each answer per player and user ID, on each side.
	local friendships = {}
	local function isFriendsWith(p, value)
		local id = userId(value, 1)
		friendships[p] = friendships[p] or {}
		if friendships[p][id] == nil then
			lookup("IsFriendsWithAsync", id)
			friendships[p][id] = table.find(friendIds(p.UserId), id) ~= nil
		end
		return friendships[p][id]
	end
	method("Player", "IsFriendsWithAsync", isFriendsWith)
	-- UserService: info for the known users among the IDs, as {Id, Username,
	-- DisplayName, HasVerifiedBadge}, leaving out unknown and invalid IDs. Roblox
	-- limits results to 250 a minute; past that the request fails with HTTP 429.
	do
		local served = {}
		method("UserService", "GetUserInfosByUserIdsAsync", function(_, ids)
			if type(ids) ~= "table" then
				error(`Unable to cast {typeof(ids)} to Array`, 2)
			end
			lookup("GetUserInfosByUserIdsAsync", table.clone(ids))
			local now = env.time()
			while served[1] and served[1] <= now - 60 do
				table.remove(served, 1)
			end
			local out = {}
			for _, value in ids do
				local id = tonumber(host.userIdOf(value))
				local info = id and id > 0 and user(id)
				if info then
					local p = players:GetPlayerByUserId(id)
					local fixture = (headless.users or {})[id] or {}
					table.insert(out, {
						Id = id,
						Username = info.Name,
						DisplayName = info.DisplayName,
						HasVerifiedBadge = if p then p.HasVerifiedBadge else fixture.HasVerifiedBadge == true,
					})
				end
			end
			if #served + #out > 250 then
				error("HTTP 429 (Too Many Requests)", 2)
			end
			for _ in out do
				table.insert(served, now)
			end
			return out
		end)
		-- A global user ID's User in this experience, as Player.User gives it.
		method("UserService", "GetUserFromGlobalUserIdAsync", function(service, value)
			if service:FindFirstAncestorOfClass("DataModel") ~= game then
				error("GetUserFromGlobalUserIdAsync can only be called from the server", 2)
			end
			local id = userId(value, 1)
			lookup("GetUserFromGlobalUserIdAsync", id)
			if id <= 0 or id ~= math.floor(id) then
				error(`GetUserFromGlobalUserIdAsync: {id} is not a valid user ID`, 2)
			end
			return host.userOf(id)
		end)
	end
	method("Player", "IsFriendsWith", isFriendsWith)
	-- Presence: friends in this server are online here; other friends are online
	-- when headless.presence[userId] describes where, with any of LastLocation,
	-- PlaceId, GameId, LocationType and LastOnline. Every player who joined this
	-- session, and each user ID in headless.pastPlayers, has played the experience.
	local played = {}
	players.PlayerAdded:Connect(function(p)
		played[p.UserId] = true
	end)
	local function friendPlayers(p)
		local list, home = {}, p:FindFirstAncestorOfClass("DataModel") or game
		local ids = friendIds((host.original(p) or p).UserId)
		for _, other in home:GetService("Players"):GetPlayers() do
			if other ~= p and table.find(ids, other.UserId) then
				table.insert(list, other)
			end
		end
		return list
	end
	local onlineCache = {}
	method("Player", "GetFriendsOnlineAsync", function(p, maxFriends)
		if p:FindFirstAncestorOfClass("DataModel") == game or p.Parent.LocalPlayer ~= p then
			error("GetFriendsOnline must be invoked on the Local Player", 0)
		end
		maxFriends = if maxFriends == nil then 200 else tonumber(maxFriends)
		if maxFriends == nil then
			error("Unable to cast value to int", 2)
		end
		local cached = onlineCache[p]
		if not cached or env.time() - cached.at >= 30 then
			lookup("GetFriendsOnlineAsync", p.UserId)
			local here, list = {}, {}
			for _, other in friendPlayers(p) do
				here[other.UserId] = true
			end
			for _, id in friendIds((host.original(p) or p).UserId) do
				local info, where = user(id), (headless.presence or {})[id]
				if not info or not (here[id] or where) then
					continue
				end
				local entry = {
					VisitorId = id,
					UserName = info.Name,
					DisplayName = info.DisplayName,
					IsOnline = true,
					LastOnline = env.DateTime.now():ToIsoDate(),
				}
				if here[id] then
					entry.LastLocation, entry.LocationType = game.Name, 4
					entry.PlaceId, entry.GameId = game.PlaceId, game.JobId
				else
					for _, key in { "LastLocation", "PlaceId", "GameId", "LocationType", "LastOnline" } do
						if where[key] ~= nil then
							entry[key] = where[key]
						end
					end
				end
				table.insert(list, entry)
			end
			cached = { at = env.time(), list = list }
			onlineCache[p] = cached
		end
		local out = {}
		for i = 1, math.min(maxFriends, #cached.list) do
			table.insert(out, table.clone(cached.list[i]))
		end
		return out
	end)
	method("Player", "GetFriendsInServerAsync", function(p)
		lookup("GetFriendsInServerAsync", p.UserId)
		return friendPlayers(p)
	end)
	method("Player", "GetFriendsWhoPlayedAsync", function(p)
		lookup("GetFriendsWhoPlayedAsync", p.UserId)
		local past = {}
		for _, id in headless.pastPlayers or {} do
			past[tonumber(id) or id] = true
		end
		local list = {}
		for _, id in friendIds((host.original(p) or p).UserId) do
			if played[id] or past[id] then
				table.insert(list, id)
			end
		end
		return list
	end)
	-- Player.User is the player's domain-scoped User in this experience. Friends in
	-- the experience are those in this server, and those whose headless.presence
	-- entry has a PlaceId among headless.places (or this place alone).
	property("Player", "User", function(p)
		return host.userOf(p.UserId)
	end)
	method("Player", "GetFriendsInUniverseAsync", function(p)
		lookup("GetFriendsInUniverseAsync", p.UserId)
		local places, here, list = {}, {}, {}
		for _, place in headless.places or { { PlaceId = game.PlaceId } } do
			places[place.PlaceId] = true
		end
		for _, other in friendPlayers(p) do
			here[other.UserId] = true
		end
		for _, id in friendIds((host.original(p) or p).UserId) do
			local where = (headless.presence or {})[id]
			if here[id] then
				table.insert(list, { User = host.userOf(id), PlaceId = game.PlaceId, GameId = game.JobId })
			elseif where and places[where.PlaceId] and user(id) then
				table.insert(list, { User = host.userOf(id), PlaceId = where.PlaceId, GameId = where.GameId })
			end
		end
		return list
	end)
	-- Invites never leave the worker. CanSendGameInviteAsync yields one frame and
	-- follows headless.canInvite: nil allows any invite, or only to a friend when a
	-- recipient is given; a boolean or function(player, recipientId) decides instead.
	-- PromptGameInvite appends {player, options} to headless.invitePrompts, and the
	-- prompt closes on the next resumption point, firing GameInvitePromptClosed on the
	-- player's client with an empty recipient list.
	headless.invitePrompts = {}
	local function invitingPlayer(p)
		if typeof(p) ~= "Instance" or not p:IsA("Player") then
			error("Player argument must be a Player", 3)
		end
		return host.original(p) or p
	end
	method("SocialService", "CanSendGameInviteAsync", function(_, p, recipient)
		recipient = host.userIdOf(recipient)
		local player = invitingPlayer(p)
		local id = if recipient == nil then nil else userId(recipient, 2)
		env.task.wait()
		local rule = headless.canInvite
		if type(rule) == "function" then
			return rule(player, id) == true
		elseif rule ~= nil then
			return rule == true
		end
		return id == nil or table.find(friendIds(player.UserId), id) ~= nil
	end)
	method("SocialService", "PromptGameInvite", function(_, p, options)
		local player = invitingPlayer(p)
		if options ~= nil and (typeof(options) ~= "Instance" or options.ClassName ~= "ExperienceInviteOptions") then
			error("Unable to cast value to ExperienceInviteOptions", 2)
		end
		table.insert(headless.invitePrompts, { player = player, options = options })
		env.task.defer(function()
			local copy = host.clientCopy(player, player)
			if copy and player.Parent == players then
				host.event(copy.Parent.Parent:GetService("SocialService"), "GameInvitePromptClosed"):fire(copy, {})
			end
		end)
	end)
	property("SocialService", "GameInvitePromptClosed", function(o)
		return host.event(o, "GameInvitePromptClosed")
	end)
	-- Parties come from headless.parties[partyId]: its members in the order they
	-- joined, each the user ID of a player in this server or a table describing a
	-- member in another server. Player.PartyId follows it.
	local function partyOf(id)
		for party, members in headless.parties or {} do
			for _, m in members do
				if m == id or (type(m) == "table" and m.UserId == id) then
					return party
				end
			end
		end
		return ""
	end
	local function partyArg(id, name)
		if type(id) ~= "string" then
			error(`invalid argument #1 to '{name}' (string expected, got {typeof(id)})`, 3)
		end
	end
	method("SocialService", "GetPartyAsync", function(_, id)
		partyArg(id, "GetPartyAsync")
		env.task.wait()
		local list = {}
		for _, m in (headless.parties or {})[id] or {} do
			if type(m) == "table" then
				table.insert(list, {
					UserId = m.UserId,
					PlaceId = m.PlaceId or game.PlaceId,
					JobId = m.JobId or "",
					PrivateServerId = m.PrivateServerId or "",
					ReservedServerAccessCode = m.ReservedServerAccessCode or "",
				})
			elseif players:GetPlayerByUserId(m) then
				table.insert(list, {
					UserId = m,
					PlaceId = game.PlaceId,
					JobId = game.JobId,
					PrivateServerId = game.PrivateServerId,
					ReservedServerAccessCode = "",
				})
			end
		end
		return list
	end)
	method("SocialService", "GetPlayersByPartyId", function(social, id)
		partyArg(id, "GetPlayersByPartyId")
		local list = {}
		for _, p in social.Parent:GetService("Players"):GetPlayers() do
			if id ~= "" and p.PartyId == id then
				table.insert(list, p)
			end
		end
		return list
	end)
	-- Experience events come from headless.experienceEvents, a list of tables with
	-- Id, the text fields, ThumbnailIds, StartTime and EndTime as DateTimes and a
	-- Status (Active by default). RSVPs are kept in headless.rsvps[userId][eventId].
	headless.rsvps, headless.rsvpPrompts = {}, {}
	local function findEvent(id)
		for _, e in headless.experienceEvents or {} do
			if e.Id == id then
				return e
			end
		end
		return nil
	end
	local function rsvpOf(id, eventId)
		return (headless.rsvps[id] or {})[eventId] or Enum.RsvpStatus.None
	end
	local function millis(value)
		return if typeof(value) == "DateTime" then value.UnixTimestampMillis else nil
	end
	local function eventInfo(e, me)
		local now = env.DateTime.now().UnixTimestampMillis
		local start, finish = millis(e.StartTime), millis(e.EndTime)
		local function time(value)
			return if typeof(value) == "DateTime" then value:ToUniversalTime() else nil
		end
		return {
			Id = e.Id,
			Title = e.Title or "",
			Subtitle = e.Subtitle or "",
			Description = e.Description or "",
			DisplayTitle = e.DisplayTitle or e.Title or "",
			DisplaySubtitle = e.DisplaySubtitle or e.Subtitle or "",
			DisplayDescription = e.DisplayDescription or e.Description or "",
			ThumbnailIds = table.clone(e.ThumbnailIds or {}),
			StartTime = time(e.StartTime),
			EndTime = time(e.EndTime),
			HasStarted = start ~= nil and now >= start,
			HasEnded = finish ~= nil and now >= finish,
			Status = e.Status or Enum.ExperienceEventStatus.Active,
			UserRsvpStatus = if me then rsvpOf(me.UserId, e.Id) else nil,
		}
	end
	local function localPlayer(social)
		return social.Parent:GetService("Players").LocalPlayer
	end
	method("SocialService", "GetExperienceEventAsync", function(social, id)
		if type(id) ~= "string" then
			error(`invalid argument #1 to 'GetExperienceEventAsync' (string expected, got {typeof(id)})`, 2)
		end
		env.task.wait()
		local e = findEvent(id)
		return if e then eventInfo(e, localPlayer(social)) else nil
	end)
	method("SocialService", "GetUpcomingExperienceEventsAsync", function(social)
		env.task.wait()
		local list = {}
		for _, e in headless.experienceEvents or {} do
			local info = eventInfo(e, localPlayer(social))
			if info.Status == Enum.ExperienceEventStatus.Active and not info.HasEnded then
				table.insert(list, { info = info, start = millis(e.StartTime) or math.huge })
			end
		end
		table.sort(list, function(a, b)
			return a.start < b.start
		end)
		for i, item in list do
			list[i] = item.info
		end
		return list
	end)
	-- The local player's RSVP to an event that exists and has not started.
	local function rsvpEvent(social, id, name)
		local me = localPlayer(social)
		if not me then
			error(`{name} can only be called from a client`, 3)
		elseif type(id) ~= "string" then
			error(`invalid argument #1 to '{name}' (string expected, got {typeof(id)})`, 3)
		end
		env.task.wait()
		local e = findEvent(id)
		if not e then
			error(`{name} failed: event {id} is not in this experience`, 3)
		elseif eventInfo(e).HasStarted then
			error(`{name} failed: event {id} has already started`, 3)
		end
		return me
	end
	method("SocialService", "GetEventRsvpStatusAsync", function(social, id)
		return rsvpOf(rsvpEvent(social, id, "GetEventRsvpStatusAsync").UserId, id)
	end)
	-- The player answers on the next resumption point: headless.rsvp is an
	-- RsvpStatus to choose, nil (the default) to close the prompt unchanged, or a
	-- function(player, eventId, current) returning one of those.
	method("SocialService", "PromptRsvpToEventAsync", function(social, id)
		local me = rsvpEvent(social, id, "PromptRsvpToEventAsync")
		local player = host.original(me) or me
		local current = rsvpOf(me.UserId, id)
		table.insert(headless.rsvpPrompts, { player = player, eventId = id })
		env.task.wait()
		local answer = headless.rsvp
		if type(answer) == "function" then
			answer = answer(player, id, current)
		end
		if typeof(answer) == "EnumItem" and answer.EnumType == Enum.RsvpStatus then
			headless.rsvps[me.UserId] = headless.rsvps[me.UserId] or {}
			headless.rsvps[me.UserId][id] = answer
			return answer
		end
		return current
	end)
	method("Player", "DistanceFromCharacter", function(p, v)
		return if p.Character then (p.Character:GetPivot().Position - v).Magnitude else 0
	end)
	method("InsertService", "LoadAsset", function(_, id)
		local model = (headless.assets or {})[id]
		if not model and host.localModel then
			local content = host.localModel(id)
			if content then
				local container = Instance.new("Model")
				for _, item in content do
					item.Parent = container
				end
				return container
			end
		end
		if not model then
			headless.missingAssets[tostring(id)] = true
			host.limit("missingAsset")
			error("Missing local asset fixture for " .. id, 2)
		end
		return model:Clone()
	end)
	-- Asset versions come from headless.assetVersions[assetId], a list of version IDs,
	-- oldest first, or of {Id, Model} entries. A version loads its Model, or the
	-- asset's headless.assets model. Both lookups yield one frame.
	local function versionEntry(entry)
		return if type(entry) == "table" then entry.Id else entry, if type(entry) == "table" then entry.Model else nil
	end
	method("InsertService", "GetLatestAssetVersionAsync", function(_, id)
		local list = (headless.assetVersions or {})[tonumber(id) or id]
		env.task.wait()
		if not list or not list[1] then
			host.limit("missingAsset")
			error("Missing asset version fixture for " .. tostring(id), 2)
		end
		return (versionEntry(list[#list]))
	end)
	method("InsertService", "LoadAssetVersion", function(_, versionId)
		env.task.wait()
		for assetId, list in headless.assetVersions or {} do
			for _, entry in list do
				local vid, model = versionEntry(entry)
				if vid == versionId then
					model = model or (headless.assets or {})[assetId]
					if model then
						return model:Clone()
					end
				end
			end
		end
		host.limit("missingAsset")
		error("Missing local asset version fixture for " .. tostring(versionId), 2)
	end)
	-- AssetService lookups yield one frame. Places come from headless.places, a list
	-- of {Name, PlaceId}, or are this place alone; bundles from headless.bundles,
	-- audio from headless.audio and packages from headless.packages, keyed by ID.
	method("AssetService", "GetGamePlacesAsync", function()
		env.task.wait()
		local list = {}
		for _, place in headless.places or { { Name = game.Name, PlaceId = game.PlaceId } } do
			table.insert(list, { Name = place.Name, PlaceId = place.PlaceId })
		end
		return host.standardPages(list, 50)
	end)
	local function int64(value)
		local n = tonumber(value)
		if n == nil or n % 1 ~= 0 then
			error(`Unable to cast {typeof(value)} to int64`, 3)
		end
		return n
	end
	method("AssetService", "GetBundleDetailsAsync", function(_, id)
		id = int64(id)
		env.task.wait()
		local bundle = (headless.bundles or {})[id]
		if not bundle then
			host.limit("missingBundle")
			error("HTTP 400 (Bad Request)", 2)
		end
		local items = {}
		for _, item in bundle.Items or {} do
			table.insert(items, table.clone(item))
		end
		return {
			Id = id,
			Name = bundle.Name or "",
			Description = bundle.Description or "",
			BundleType = bundle.BundleType or "BodyParts",
			Items = items,
		}
	end)
	method("AssetService", "GetAudioMetadataAsync", function(_, ids)
		if type(ids) ~= "table" then
			error(`Unable to cast {typeof(ids)} to Array`, 2)
		elseif #ids > 30 then
			error("GetAudioMetadataAsync accepts at most 30 IDs", 2)
		end
		env.task.wait()
		local list = {}
		for _, value in ids do
			local id = tostring(value):match("(%d+)$") or tostring(value)
			local entry, audio = { AssetId = id }, (headless.audio or {})[tonumber(id)]
			if audio then
				entry.Title, entry.Artist, entry.Duration = audio.Title or "", audio.Artist or "", audio.Duration or 0
				entry.AudioType = audio.AudioType
			else
				host.limit("missingAudio")
			end
			table.insert(list, entry)
		end
		return list
	end)
	method("AssetService", "GetAssetIdsForPackageAsync", function(_, id)
		id = int64(id)
		env.task.wait()
		local ids = (headless.packages or {})[id]
		if not ids then
			host.limit("missingAsset")
			error("Missing package fixture for " .. id, 2)
		end
		return table.clone(ids)
	end)
	-- Sounds play on the virtual clock once headless.soundLengths gives their length:
	-- TimePosition advances by PlaybackSpeed, a looped sound wraps and fires DidLoop,
	-- and any other sound stops at its end and fires Ended. No audio is produced. Play
	-- starts from the TimePosition a script last set, or 0. With
	-- PlaybackRegionsEnabled, PlaybackRegion (unless its ends are equal) bounds where
	-- playback starts and stops, within 0 and TimeLength, and LoopRegion (unless its
	-- ends are equal) where a looped sound wraps, within the playback region.
	do
		local sounds = {}
		local soundClock
		local function regions(sound, length)
			local start, stop = 0, length
			if sound.PlaybackRegionsEnabled then
				local play = sound.PlaybackRegion
				if play.Min ~= play.Max then
					start, stop = math.clamp(play.Min, 0, length), math.clamp(play.Max, 0, length)
				end
				local loop = sound.LoopRegion
				if loop.Min ~= loop.Max then
					return start, stop, math.clamp(loop.Min, start, stop), math.clamp(loop.Max, start, stop)
				end
			end
			return start, stop, start, stop
		end
		local function soundFrame(dt)
			for sound, state in sounds do
				local length = (headless.soundLengths or {})[sound.SoundId]
				if not sound.Parent then
					sounds[sound] = nil
					continue
				elseif not sound.Playing or not length or length <= 0 then
					continue
				end
				local _, stop, from, to = regions(sound, length)
				local at = sound.TimePosition + dt * sound.PlaybackSpeed
				if at >= to and sound.Looped and to > from then
					at = from + (at - to) % (to - from)
					state.loops += 1
					sound.TimePosition, state.at = at, at
					sound.DidLoop:fire(sound.SoundId, state.loops)
				elseif at >= stop then
					sound.Playing = false
					sound.TimePosition, state.at = stop, stop
					sound.Ended:fire(sound.SoundId)
				else
					sound.TimePosition, state.at = at, at
				end
			end
		end
		local function soundState(sound)
			local state = sounds[sound]
			if not state then
				state = { loops = 0, start = sound.TimePosition }
				sounds[sound] = state
				soundClock = soundClock or heartbeat:Connect(soundFrame)
			end
			return state
		end
		method("Sound", "Play", function(s)
			local state = soundState(s)
			-- A TimePosition playback did not write is one a script set.
			if state.at == nil or s.TimePosition ~= state.at then
				state.start = s.TimePosition
			end
			-- A start outside the playback region starts at the region's start.
			local length = (headless.soundLengths or {})[s.SoundId]
			local begin = state.start
			if length and length > 0 then
				local from, stop = regions(s, length)
				if begin < from or begin >= stop then
					begin = from
				end
			end
			s.TimePosition, state.at = begin, begin
			s.Playing = true
			s.Played:fire(s.SoundId)
		end)
		method("Sound", "Stop", function(s)
			local state = soundState(s)
			s.Playing = false
			s.TimePosition, state.at, state.start, state.loops = 0, 0, 0, 0
			s.Stopped:fire(s.SoundId)
		end)
		method("Sound", "Pause", function(s)
			if s.Playing then
				s.Playing = false
				s.Paused:fire(s.SoundId)
			end
		end)
		method("Sound", "Resume", function(s)
			soundState(s)
			if not s.Playing then
				s.Playing = true
				s.Resumed:fire(s.SoundId)
			end
		end)
	end
	-- Server details come from headless.server: PrivateServerOwnerId (0 by default),
	-- and, on the server only, ServerRegion ("", as in Studio) and MatchmakingType
	-- (Default). Clients see an empty region and the Default matchmaking type, as in
	-- Roblox. Genre is left unreadable: Roblox documents it as broken. RunService
	-- always points at the DataModel's RunService.
	do
		local function server(dm)
			return if dm == game then headless.server or {} else {}
		end
		host.derivedProps.derive("DataModel", {
			RunService = {
				function(dm)
					return dm:GetService("RunService")
				end,
			},
			PrivateServerOwnerId = {
				function()
					return (headless.server or {}).PrivateServerOwnerId or 0
				end,
			},
			ServerRegion = {
				function(dm)
					return server(dm).ServerRegion or ""
				end,
			},
			MatchmakingType = {
				function(dm)
					return server(dm).MatchmakingType or Enum.MatchmakingType.Default
				end,
			},
		})
	end
	-- Movement and camera modes the settings menu offers, per PlayerScripts. Each set
	-- starts as Roblox's defaults; the first Register call replaces it with that mode,
	-- later calls add one, and Clear empties it. The settings menu is not simulated,
	-- so headless.movementModes(player) reports the sets of the player's client.
	do
		local SETS = {
			ComputerMovement = { Enum.ComputerMovementMode, { "Default", "KeyboardMouse", "ClickToMove" } },
			ComputerCameraMovement = { Enum.ComputerCameraMovementMode, { "Default", "Classic", "Follow" } },
			TouchMovement = { Enum.TouchMovementMode, { "Default", "Thumbstick", "ClickToMove", "DynamicThumbstick" } },
			TouchCameraMovement = { Enum.TouchCameraMovementMode, { "Default", "Classic", "Follow" } },
		}
		local sets = {}
		local function setOf(ps, key)
			sets[ps] = sets[ps] or {}
			local s = sets[ps][key]
			if not s then
				s = { custom = false, list = {} }
				local enum, defaults = SETS[key][1], SETS[key][2]
				for _, name in defaults do
					table.insert(s.list, (enum :: any)[name])
				end
				sets[ps][key] = s
			end
			return s
		end
		for key, entry in SETS do
			local enum = entry[1]
			local enumName = (tostring(enum):gsub("^Enum%.", ""))
			method("PlayerScripts", "Register" .. key .. "Mode", function(ps, mode)
				local item = enumArg(mode, enum, 1, enumName)
				local s = setOf(ps, key)
				if not s.custom then
					s.custom = true
					table.clear(s.list)
				end
				if not table.find(s.list, item) then
					table.insert(s.list, item)
				end
			end)
			method("PlayerScripts", "Clear" .. key .. "Modes", function(ps)
				local s = setOf(ps, key)
				s.custom = true
				table.clear(s.list)
			end)
		end
		function headless.movementModes(player)
			local world = headless.clientGame(player)
			local me = world:GetService("Players").LocalPlayer
			local ps = me and me:FindFirstChildOfClass("PlayerScripts")
			local out = {}
			for key in SETS do
				out[key] = if ps then table.clone(setOf(ps, key).list) else {}
			end
			return out
		end
	end
	-- A sound loads when headless.soundLengths gives its SoundId's length. A SoundId set
	-- during the session loads on the next frame and fires Loaded; sounds already in
	-- the place have loaded. IsPaused is whether the sound is not playing, and
	-- PlaybackLoudness is 0, since no audio is produced.
	do
		local pending = {}
		local function known(id)
			return id ~= "" and (headless.soundLengths or {})[id] ~= nil
		end
		host.afterWrite.SoundId = function(sound, id)
			if not sound:IsA("Sound") then
				return
			end
			pending[sound] = id
			env.task.defer(function()
				if pending[sound] == id and sound.SoundId == id and known(id) then
					pending[sound] = nil
					sound.Loaded:fire(id)
				end
			end)
		end
		host.derivedProps.derive("Sound", {
			IsLoaded = {
				function(sound)
					local id = sound.SoundId
					if id ~= "" and not known(id) then
						host.limit("missingSoundLength")
					end
					return known(id) and pending[sound] == nil
				end,
			},
			IsPaused = {
				function(sound)
					return not sound.Playing
				end,
			},
			PlaybackLoudness = {
				function()
					return 0
				end,
			},
		})
	end
	-- An ImageLabel's or ImageButton's image has loaded once it is set, from the next
	-- frame for an Image set during the session, unless headless.missingImages[image]
	-- marks it as one that never loads, as a moderated image does. A blank Image has
	-- nothing to load and reads false.
	do
		local pending, before = {}, {}
		local function loaded(obj)
			local image = obj.Image
			return image ~= "" and not (headless.missingImages or {})[image] and pending[obj] == nil
		end
		local afterImage = host.afterWrite.Image
		host.afterWrite.Image = function(obj, image, ...)
			if afterImage then
				afterImage(obj, image, ...)
			end
			if not (obj:IsA("ImageLabel") or obj:IsA("ImageButton")) then
				return
			end
			local was = before[obj]
			before[obj] = nil
			pending[obj] = image
			if was then
				host.event(obj, "IsLoaded"):fire()
				host.event(obj, "Changed"):fire("IsLoaded")
			end
			env.task.defer(function()
				if pending[obj] == image then
					pending[obj] = nil
					if loaded(obj) then
						host.event(obj, "IsLoaded"):fire()
						host.event(obj, "Changed"):fire("IsLoaded")
					end
				end
			end)
		end
		for _, class in { "ImageLabel", "ImageButton" } do
			host.derivedProps.derive(class, {
				IsLoaded = { loaded },
				Image = {
					host.derivedProps.stored("Image", ""),
					function(obj)
						before[obj] = loaded(obj)
					end,
				},
			})
		end
	end
	method("ReplicatedFirst", "RemoveDefaultLoadingScreen", function(self)
		self:SetAttribute("LoadingScreenRemoved", true)
	end)
	-- Core UI menus, kept per GuiService, so each client has its own. The inspect
	-- menu opens only while enabled, and headless.inspectMenu(player) returns what
	-- it shows on that player's client: {userId} or {description, name}, or nil.
	do
		local menus = {}
		local function state(gs)
			menus[gs] = menus[gs] or { inspect = true, paused = true, emotes = false }
			return menus[gs]
		end
		method("GuiService", "SetInspectMenuEnabled", function(gs, enabled)
			state(gs).inspect = not not enabled
		end)
		method("GuiService", "GetInspectMenuEnabled", function(gs)
			return state(gs).inspect
		end)
		method("GuiService", "InspectPlayerFromUserId", function(gs, userId)
			userId = host.userIdOf(userId)
			if type(userId) ~= "number" then
				error(`Unable to cast {typeof(userId)} to int64`, 2)
			end
			local s = state(gs)
			if s.inspect then
				s.showing = { userId = userId }
			end
		end)
		method("GuiService", "InspectPlayerFromHumanoidDescription", function(gs, description, name)
			if typeof(description) ~= "Instance" or not description:IsA("HumanoidDescription") then
				error("InspectPlayerFromHumanoidDescription expects a HumanoidDescription", 2)
			end
			local s = state(gs)
			if s.inspect then
				s.showing = { description = description, name = tostring(name or "") }
			end
		end)
		method("GuiService", "CloseInspectMenu", function(gs)
			state(gs).showing = nil
		end)
		method("GuiService", "SetEmotesMenuOpen", function(gs, open)
			state(gs).emotes = not not open
		end)
		method("GuiService", "GetEmotesMenuOpen", function(gs)
			return state(gs).emotes
		end)
		method("GuiService", "SetGameplayPausedNotificationEnabled", function(gs, enabled)
			state(gs).paused = not not enabled
		end)
		method("GuiService", "GetGameplayPausedNotificationEnabled", function(gs)
			return state(gs).paused
		end)
		function headless.inspectMenu(player)
			local s = menus[headless.clientGame(player):GetService("GuiService")]
			return s and s.showing
		end
	end
	-- Notifications, kept per GuiService. A notification shows at the next resumption
	-- point, running OnDisplay, and stays until DismissNotification or a button press,
	-- which run OnActivated and then OnDismiss. headless.notifications(player) lists
	-- the ones showing on a client and headless.pressNotification(player, id, button)
	-- presses a button by its index or text.
	do
		local showing = {}
		local function list(gs)
			showing[gs] = showing[gs] or {}
			return showing[gs]
		end
		local function callback(info, key)
			local fn = info[key]
			if fn ~= nil and type(fn) ~= "function" then
				error(`{key} must be a function`, 4)
			end
			local event = signal()
			if fn then
				event:Connect(fn)
			end
			return event
		end
		local function dismiss(gs, id)
			local active = list(gs)
			for i, n in active do
				if n.id == id then
					table.remove(active, i)
					n.dismiss:fire()
					return true
				end
			end
			return false
		end
		method("GuiService", "SendNotification", function(gs, info)
			if type(info) ~= "table" then
				error(`Unable to cast {typeof(info)} to Dictionary`, 2)
			end
			for _, key in { "Title", "Text", "Icon" } do
				if info[key] ~= nil and type(info[key]) ~= "string" then
					error(`{key} must be a string`, 2)
				end
			end
			local buttons = {}
			if info.Buttons ~= nil and type(info.Buttons) ~= "table" then
				error("Buttons must be an array of button tables", 2)
			end
			for i, b in info.Buttons or {} do
				if type(b) ~= "table" or type(b.Text) ~= "string" then
					error(`Button {i} needs a Text string`, 2)
				end
				local kind = b.ButtonType
				if kind ~= nil and not (typeof(kind) == "EnumItem" and kind.EnumType == Enum.NotificationButtonType) then
					error(`Button {i} ButtonType must be a NotificationButtonType`, 2)
				end
				table.insert(buttons, {
					Text = b.Text,
					ButtonType = kind or Enum.NotificationButtonType.Primary,
					activated = callback(b, "OnActivated"),
				})
			end
			local n = {
				id = game:GetService("HttpService"):GenerateGUID(false),
				Title = info.Title or "",
				Text = info.Text or "",
				Icon = info.Icon or "",
				buttons = buttons,
				display = callback(info, "OnDisplay"),
				dismiss = callback(info, "OnDismiss"),
			}
			table.insert(list(gs), n)
			env.task.defer(function()
				if table.find(list(gs), n) then
					n.display:fire()
				end
			end)
			return n.id
		end)
		method("GuiService", "DismissNotification", function(gs, id)
			if type(id) ~= "string" then
				error(`Unable to cast {typeof(id)} to string`, 2)
			end
			return dismiss(gs, id)
		end)
		function headless.notifications(player)
			local out = {}
			for _, n in list(headless.clientGame(player):GetService("GuiService")) do
				local texts = {}
				for _, b in n.buttons do
					table.insert(texts, b.Text)
				end
				table.insert(out, { id = n.id, Title = n.Title, Text = n.Text, Icon = n.Icon, Buttons = texts })
			end
			return out
		end
		function headless.pressNotification(player, id, button)
			local gs = headless.clientGame(player):GetService("GuiService")
			for _, n in list(gs) do
				if n.id == id then
					for i, b in n.buttons do
						if i == button or b.Text == button then
							host.onClient(player, function()
								b.activated:fire()
								dismiss(gs, id)
							end)
							return
						end
					end
					error(`Notification has no button {button}`, 2)
				end
			end
			error(`No notification {id} is showing`, 2)
		end
	end
	-- The top bar's transparency, kept per client PlayerGui. Roblox raises an error
	-- for GetTopbarTransparency on the server; SetTopbarTransparency does the same here.
	do
		local topbar = {}
		local function clientOnly(gui, name)
			local root = gui:FindFirstAncestorOfClass("DataModel")
			if not root or root == game then
				error(name .. " can only be called from a LocalScript", 3)
			end
		end
		property("PlayerGui", "TopbarTransparencyChangedSignal", function(gui)
			return host.event(gui, "TopbarTransparencyChangedSignal")
		end)
		method("PlayerGui", "GetTopbarTransparency", function(gui)
			clientOnly(gui, "GetTopbarTransparency")
			return topbar[gui] or 0.5
		end)
		method("PlayerGui", "SetTopbarTransparency", function(gui, transparency)
			clientOnly(gui, "SetTopbarTransparency")
			if type(transparency) ~= "number" then
				error(`Unable to cast {typeof(transparency)} to float`, 2)
			end
			local value = math.clamp(transparency, 0, 1)
			if value ~= (topbar[gui] or 0.5) then
				topbar[gui] = value
				host.event(gui, "TopbarTransparencyChangedSignal"):fire(value)
			end
		end)
	end
	-- A PlayerGui's ScreenOrientation starts as StarterGui's. CurrentScreenOrientation is
	-- what the screen shows: Portrait while headless.viewport is taller than wide, else
	-- LandscapeRight when a TouchEnabled client asks for it and LandscapeLeft otherwise.
	-- The viewport does not turn by itself when a phone's preference changes; a test sets
	-- it, and the change signal fires on the next frame.
	do
		local derive = host.derivedProps.derive
		local O = Enum.ScreenOrientation
		local function preferred(gui)
			local ok, v = pcall(host.rawGet, gui, "ScreenOrientation")
			return if ok then v else game:GetService("StarterGui").ScreenOrientation
		end
		local function current(gui, view)
			view = view or headless.viewport or Vector2.new(1280, 720)
			if view.Y > view.X then
				return O.Portrait
			end
			local world = gui:FindFirstAncestorOfClass("DataModel")
			local input = world and world ~= game and world:GetService("UserInputService")
			if input and input.TouchEnabled and preferred(gui) == O.LandscapeRight then
				return O.LandscapeRight
			end
			return O.LandscapeLeft
		end
		local function announce(gui)
			host.event(gui, "CurrentScreenOrientation"):fire()
			host.event(gui, "Changed"):fire("CurrentScreenOrientation")
		end
		local before = {}
		derive("PlayerGui", {
			ScreenOrientation = {
				preferred,
				function(gui, v)
					local item = if typeof(v) == "EnumItem" and v.EnumType == O then v
						elseif type(v) == "string" then O:FromName(v)
						elseif type(v) == "number" then O:FromValue(v)
						else nil
					if not item then
						error(`Unable to assign property ScreenOrientation. Invalid value {tostring(v)} for enum ScreenOrientation`, 0)
					elseif item ~= v then
						gui.ScreenOrientation = item
						return true
					end
					before[gui] = current(gui)
					return nil
				end,
			},
			CurrentScreenOrientation = {
				function(gui)
					return current(gui)
				end,
			},
		})
		local afterOrientation = host.afterWrite.ScreenOrientation
		host.afterWrite.ScreenOrientation = function(o, v, ...)
			if afterOrientation then
				afterOrientation(o, v, ...)
			end
			local was = before[o]
			before[o] = nil
			if was ~= nil and was ~= current(o) then
				announce(o)
			end
		end
		-- Only clients have a screen, so the viewport is watched once one starts.
		local seen = headless.viewport or Vector2.new(1280, 720)
		host.watchOrientation = function()
			seen = headless.viewport or Vector2.new(1280, 720)
			heartbeat:Connect(function()
				local view = headless.viewport or Vector2.new(1280, 720)
				if view == seen then
					return
				end
				local old = seen
				seen = view
				for _, player in game:GetService("Players"):GetPlayers() do
					local copy = host.clientCopy(player, player)
					local gui = copy and copy:FindFirstChildOfClass("PlayerGui")
					if gui and current(gui, old) ~= current(gui, view) then
						host.onClient(player, function()
							announce(gui)
						end)
					end
				end
			end)
		end
	end
	local core = {}
	-- CoreGuiType.All sets every type.
	method("StarterGui", "SetCoreGuiEnabled", function(s, key, value)
		core[s] = core[s] or {}
		if key == Enum.CoreGuiType.All then
			for _, item in Enum.CoreGuiType:GetEnumItems() do
				core[s][item] = value
			end
		end
		core[s][key] = value
	end)
	method("StarterGui", "GetCoreGuiEnabled", function(s, key)
		return not core[s] or core[s][key] ~= false
	end)
	method("SoundService", "PlayLocalSound", function(_, s)
		s:Play()
	end)
	-- The listener, kept per SoundService so each client has its own: the current
	-- camera by default, a CFrame, or a BasePart. No audio is mixed, so it changes
	-- nothing else. The mixer clock is the game's virtual time.
	do
		local listeners = {}
		local Listener = Enum.ListenerType
		method("SoundService", "SetListener", function(service, kind, value)
			if typeof(kind) ~= "EnumItem" or kind.EnumType ~= Listener then
				error(`Unable to cast {typeof(kind)} to ListenerType`, 2)
			elseif kind == Listener.CFrame and typeof(value) ~= "CFrame" then
				error("SetListener expects a CFrame for ListenerType.CFrame", 2)
			elseif
				(kind == Listener.ObjectPosition or kind == Listener.ObjectCFrame)
				and not (typeof(value) == "Instance" and value:IsA("BasePart"))
			then
				error(`SetListener expects a BasePart for ListenerType.{kind.Name}`, 2)
			end
			listeners[service] = { kind = kind, value = if kind == Listener.Camera then nil else value }
		end)
		method("SoundService", "GetListener", function(service)
			local l = listeners[service]
			if not l then
				return Listener.Camera, nil
			end
			return l.kind, l.value
		end)
		method("SoundService", "GetMixerTime", function()
			return env.time()
		end)
	end
	local device = {
		MouseBehavior = Enum.MouseBehavior.Default,
		MouseDeltaSensitivity = 1,
		MouseEnabled = true,
		KeyboardEnabled = true,
		TouchEnabled = false,
		GamepadEnabled = false,
		VREnabled = false,
		AccelerometerEnabled = false,
		GyroscopeEnabled = false,
		MouseIconEnabled = true,
		PreferredInput = Enum.PreferredInput.KeyboardAndMouse,
	}
	-- Screen areas, in pixels from the screen's top-left corner, from headless.guiInsets:
	-- Topbar, the top bar's height (58), Controls, the width the Roblox buttons take at
	-- its left (164, from Roblox's GetInsetArea example), and Device, a Rect of the
	-- device's cutout insets (none). GUI positions count from the CoreUISafeInsets
	-- corner, below the top bar, as AbsolutePosition and InputObject.Position do.
	do
		local function areas()
			local view = headless.viewport or Vector2.new(1280, 720)
			local insets = headless.guiInsets or {}
			local topbar, controls = insets.Topbar or 58, insets.Controls or 164
			local device = insets.Device or Rect.new(0, 0, 0, 0)
			local left, top = device.Min.X, device.Min.Y
			local right, bottom = view.X - device.Max.X, view.Y - device.Max.Y
			local A = Enum.ScreenInsets
			return {
				[A.None] = Rect.new(0, 0, view.X, view.Y),
				[A.DeviceSafeInsets] = Rect.new(left, top, right, bottom),
				[A.CoreUISafeInsets] = Rect.new(left, top + topbar, right, bottom),
				[A.TopbarSafeInsets] = Rect.new(left + controls, top, right, top + topbar),
			}
		end
		function host.insetArea(which)
			local all = areas()
			local origin = all[Enum.ScreenInsets.CoreUISafeInsets].Min
			local area = all[which]
			return Rect.new(area.Min - origin, area.Max - origin)
		end
		function host.guiInset()
			local all = areas()
			local core, full = all[Enum.ScreenInsets.CoreUISafeInsets], all[Enum.ScreenInsets.None]
			return core.Min - full.Min, full.Max - core.Max
		end
		method("GuiService", "GetInsetArea", function(_, which)
			return host.insetArea(enumArg(which, Enum.ScreenInsets, 1, "ScreenInsets"))
		end)
		method("GuiService", "GetGuiInset", function()
			return host.guiInset()
		end)
		host.screenAreas = areas
	end
	local layout
	do
		local function resolve(value, size)
			return Vector2.new(size.X * value.X.Scale + value.X.Offset, size.Y * value.Y.Scale + value.Y.Offset)
		end
		local area, arrange, arrangeIn, canvasOf, bars, sizeIn
		local measuring = {}
		-- One reading of the layout keeps what it works out, since the tree does not
		-- change during it.
		local memo = { depth = 0, ctx = 0, cache = {} }
		local function memoized(kind, fn)
			return function(obj, a, b, c)
				local slot = memo.cache[memo.ctx]
				if not slot then
					slot = {}
					memo.cache[memo.ctx] = slot
				end
				local key = kind .. tostring(a)
				local byKind = slot[key]
				if not byKind then
					byKind = {}
					slot[key] = byKind
				end
				local hit = byKind[obj]
				if hit and hit.b == b and hit.c == c then
					return table.unpack(hit.r, 1, hit.r.n)
				end
				local r = table.pack(fn(obj, a, b, c))
				byKind[obj] = { b = b, c = c, r = r }
				return table.unpack(r, 1, r.n)
			end
		end
		-- Outermost calls start with an empty memo, since the tree may have changed.
		local function reading(fn)
			return function(...)
				if memo.depth > 0 then
					return fn(...)
				end
				memo.depth = 1
				table.clear(memo.cache)
				local r = table.pack(pcall(fn, ...))
				memo.depth = 0
				table.clear(memo.cache)
				if not r[1] then
					error(r[2], 0)
				end
				return table.unpack(r, 2, r.n)
			end
		end
		-- A UIScale scales its parent GuiObject and what it holds, or what a
		-- LayerCollector holds, about the object's AnchorPoint. An area's factor is the
		-- product of the scales of its object and the GUI objects above it; offsets in
		-- the area scale by it.
		local function uiScale(obj)
			local s = obj:FindFirstChildOfClass("UIScale")
			return if s then math.max(s.Scale, 0) else 1
		end
		local function factorOf(obj)
			local f = 1
			while obj and obj:IsA("GuiBase2d") do
				f *= uiScale(obj)
				obj = obj.Parent
			end
			return f
		end
		local function scaled(value, box, f)
			return Vector2.new(box.X * value.X.Scale + f * value.X.Offset, box.Y * value.Y.Scale + f * value.Y.Offset)
		end
		-- A UIPadding's top-left and bottom-right insets, relative to the padded size.
		local function padding(obj, size, f)
			local p = obj:FindFirstChildOfClass("UIPadding")
			if not p then
				return Vector2.zero, Vector2.zero
			end
			local function px(u, along)
				return along * u.Scale + f * u.Offset
			end
			return Vector2.new(px(p.PaddingLeft, size.X), px(p.PaddingTop, size.Y)),
				Vector2.new(px(p.PaddingRight, size.X), px(p.PaddingBottom, size.Y))
		end
		-- UISizeConstraint's limits, in unscaled pixels.
		local function limited(obj, d)
			local limit = obj:FindFirstChildOfClass("UISizeConstraint")
			return if limit then d:Max(limit.MinSize):Min(limit.MaxSize) else d
		end
		-- An aspect ratio, then the size limits. FitWithinMaxSize takes the largest size
		-- of the ratio within the object's own. ScaleWithParentSize keeps the
		-- DominantAxis and sets the other axis by the ratio, fitting within the parent
		-- when that would pass it. Roblox does not document the order of the two
		-- constraints or how ScaleWithParentSize uses the parent.
		local function constrain(obj, d, parent)
			local ratio = obj:FindFirstChildOfClass("UIAspectRatioConstraint")
			if ratio and ratio.AspectRatio > 0 then
				local r = ratio.AspectRatio
				local function fit(within)
					return if within.X / r <= within.Y then Vector2.new(within.X, within.X / r) else Vector2.new(within.Y * r, within.Y)
				end
				if ratio.AspectType == Enum.AspectType.ScaleWithParentSize then
					d = if ratio.DominantAxis == Enum.DominantAxis.Height
						then Vector2.new(d.Y * r, d.Y)
						else Vector2.new(d.X, d.X / r)
					if d.X > parent.X + 1e-6 or d.Y > parent.Y + 1e-6 then
						d = fit(parent)
					end
				else
					d = fit(d)
				end
			end
			return limited(obj, d)
		end
		local TEXT = { TextLabel = true, TextButton = true, TextBox = true }
		-- What an automatically sized object holds, in unscaled pixels: its layout's
		-- content or its children's extent, and its text, with its padding. Children
		-- are placed as if it kept its Size.
		local function contentOf(obj, d, f)
			local size = d * f
			local tl, br = padding(obj, size, f)
			local box = size - tl - br
			local extent = Vector2.zero
			local l = obj:FindFirstChildWhichIsA("UIGridStyleLayout")
			if l then
				extent = arrangeIn(l, Vector2.zero, box, f).content
			else
				for _, child in obj:GetChildren() do
					if child:IsA("GuiObject") and child.Visible then
						local s = sizeIn(child, box, f)
						local at = scaled(child:GetStyled("Position"), box, f) - child:GetStyled("AnchorPoint") * s
						extent = extent:Max(at + s)
					end
				end
			end
			extent /= f
			if TEXT[obj.ClassName] and host.textExtent then
				local auto = obj.AutomaticSize
				local width = if auto == Enum.AutomaticSize.Y and obj.TextWrapped
					then math.max(0, d.X - (tl.X + br.X) / f)
					else math.huge
				extent = extent:Max(host.textExtent(obj, width))
			end
			return extent + (tl + br) / f
		end
		-- AutomaticSize grows an object on its axes to hold its content, with Size as the
		-- least size and UISizeConstraint's limits. ScrollingFrames grow their canvas
		-- instead (AutomaticCanvasSize).
		local function automatic(obj, d, f)
			local auto = obj.AutomaticSize
			if auto == Enum.AutomaticSize.None or measuring[obj] or obj:IsA("ScrollingFrame") then
				return d
			end
			measuring[obj] = true
			local ok, extent = pcall(contentOf, obj, d, f)
			measuring[obj] = nil
			if not ok then
				error(extent, 0)
			end
			return limited(
				obj,
				Vector2.new(
					if auto ~= Enum.AutomaticSize.Y then math.max(d.X, extent.X) else d.X,
					if auto ~= Enum.AutomaticSize.X then math.max(d.Y, extent.Y) else d.Y
				)
			)
		end
		-- An object's size in an area of the given size and factor: its Size, or a
		-- layout's, constrained and grown in unscaled pixels, then scaled by the area's
		-- factor and its own UIScale.
		function sizeIn(obj, box, f, given)
			if f <= 0 then
				return Vector2.zero
			end
			local own = uiScale(obj)
			local d = constrain(obj, (given or scaled(obj:GetStyled("Size"), box, f)) / f, box / f)
			d = automatic(obj, d, f * own)
			return d * f * own
		end
		-- A visible GuiObject beside a UIListLayout or UIGridLayout is placed by it.
		local function placer(obj)
			if not obj.Visible then
				return nil
			end
			local l = obj.Parent:FindFirstChildWhichIsA("UIGridStyleLayout")
			if l then
				return l
			end
			-- A table's cells are the children of its rows.
			local row = obj.Parent
			if row:IsA("GuiObject") and row.Visible and row.Parent then
				local t = row.Parent:FindFirstChildWhichIsA("UITableLayout")
				if t then
					return t
				end
			end
			return nil
		end
		-- The size of the face a SurfaceGui draws on, in pixels.
		local function surface(gui)
			local part = gui.Adornee or gui.Parent
			if gui.SizingMode ~= Enum.SurfaceGuiSizingMode.PixelsPerStud or not (part and part:IsA("BasePart")) then
				return gui.CanvasSize
			end
			local s, face = part.Size, gui.Face
			local side = face == Enum.NormalId.Left or face == Enum.NormalId.Right
			local flat = face == Enum.NormalId.Top or face == Enum.NormalId.Bottom
			return Vector2.new(if side or flat then s.Z else s.X, if flat then s.X else s.Y) * gui.PixelsPerStud
		end
		-- A BillboardGui's Size counts studs as seen from its distance plus pixels, to
		-- the half pixel, and is nothing behind the camera or past MaxDistance.
		local function billboard(gui)
			local at = gui.Adornee or gui.Parent
			if at and at:IsA("Model") then
				at = at:GetPivot().Position
			elseif at and at:IsA("Attachment") then
				at = at.WorldPosition
			elseif at and at:IsA("BasePart") then
				at = at.Position
			else
				return Vector2.zero
			end
			local owner = host.contextOf(gui)
			local camera = (if owner then owner.game else game):GetService("Workspace").CurrentCamera
			if not camera then
				return Vector2.zero
			end
			local depth = -camera.CFrame:PointToObjectSpace(at + gui.StudsOffsetWorldSpace).Z - gui.StudsOffset.Z
			if depth <= 0 or (camera.CFrame.Position - at).Magnitude > gui.MaxDistance then
				return Vector2.zero
			end
			local stud = camera.ViewportSize.Y / (2 * math.tan(math.rad(camera.FieldOfView) / 2) * depth)
			local s = gui.Size
			local function half(v)
				return math.max(0, math.floor(v * 2 + 0.5) / 2)
			end
			return Vector2.new(half(s.X.Scale * stud + s.X.Offset), half(s.Y.Scale * stud + s.Y.Offset))
		end
		function layout(obj, size)
			if obj:IsA("SurfaceGui") then
				return if size then surface(obj) else Vector2.zero
			end
			-- A server has no screen: its ScreenGuis are 800 by 600 and its BillboardGuis
			-- empty, unless a test sets headless.viewport.
			if obj:IsA("LayerCollector") and not headless.viewport and not host.contextOf(obj) then
				return if size and obj:IsA("ScreenGui") then Vector2.new(800, 600) else Vector2.zero
			end
			if obj:IsA("ScreenGui") then
				local a = host.insetArea(obj.ScreenInsets)
				return if size then a.Max - a.Min else a.Min
			end
			if obj:IsA("BillboardGui") then
				return if size then billboard(obj) else Vector2.zero
			end
			if obj:IsA("LayerCollector") then
				return if size then headless.viewport or Vector2.new(1280, 720) else Vector2.zero
			end
			if not obj:IsA("GuiObject") then
				return Vector2.zero
			end
			local l = obj.Parent and placer(obj)
			local placed = l and arrange(l).items[obj]
			if placed then
				return if size then placed.size else placed.pos
			end
			-- Outside a GUI only offsets count.
			local origin, box, f = Vector2.zero, Vector2.zero, 1
			if obj.Parent then
				origin, box, f = area(obj.Parent)
			end
			-- Styled values, and explicitly set ones, place the object.
			local s = sizeIn(obj, box, f)
			if size then
				return s
			end
			return origin + scaled(obj:GetStyled("Position"), box, f) - obj:GetStyled("AnchorPoint") * s
		end
		-- Where an object's children go: a ScrollingFrame's canvas starts CanvasPosition
		-- above and left of the frame and has its CanvasSize.
		function area(obj)
			if obj:IsA("ScrollingFrame") and obj.Parent then
				-- The window follows the scroll bar the automatic canvas shows, measured
				-- with the children placed as if it did not.
				local canvas, full = canvasOf(obj, false), nil
				if obj.AutomaticCanvasSize ~= Enum.AutomaticSize.None and not measuring[obj] then
					measuring[obj] = true
					local ok, result = pcall(canvasOf, obj, true)
					measuring[obj] = nil
					full = if ok then result else error(result, 0)
				end
				local box = canvas:Max(bars(obj, full or canvas))
				local f = factorOf(obj)
				local tl, br = padding(obj, box, f)
				return layout(obj, false) - obj.CanvasPosition + tl, box - tl - br, f
			elseif obj:IsA("LayerCollector") then
				return layout(obj, false), layout(obj, true) * uiScale(obj), factorOf(obj)
			elseif obj:IsA("GuiBase2d") then
				local f, origin, size = factorOf(obj), layout(obj, false), layout(obj, true)
				local tl, br = padding(obj, size, f)
				return origin + tl, size - tl - br, f
			end
			return Vector2.zero, Vector2.zero, 1
		end
		local function align(item, free)
			local name = item.Name
			if name == "Center" then
				return free / 2
			end
			return if name == "Right" or name == "Bottom" then free else 0
		end
		-- The visible GuiObject siblings of a layout in its SortOrder: LayoutOrder, then
		-- the order they were added, or Name.
		local function members(l)
			local list = {}
			if not l.Parent then
				return list
			end
			for i, child in l.Parent:GetChildren() do
				if child:IsA("GuiObject") and child.Visible then
					table.insert(list, { obj = child, i = i })
				end
			end
			local byName = l.SortOrder == Enum.SortOrder.Name
			table.sort(list, function(a, b)
				if byName then
					if a.obj.Name ~= b.obj.Name then
						return a.obj.Name < b.obj.Name
					end
				elseif a.obj.LayoutOrder ~= b.obj.LayoutOrder then
					return a.obj.LayoutOrder < b.obj.LayoutOrder
				end
				return a.i < b.i
			end)
			return list
		end
		local function vector(main, a, b)
			return if main == "X" then Vector2.new(a, b) else Vector2.new(b, a)
		end
		-- A list lays its members along FillDirection with Padding between them, aligned
		-- in the parent; with Wraps, a member that would pass the parent's edge starts a
		-- new line. Members on a line align across it by ItemLineAlignment, or their
		-- UIFlexItem's, where Stretch fills the line. Flex along the line: the main
		-- axis's flex Fill, or a member's UIFlexItem (Grow, Shrink, Fill or Custom
		-- ratios), shares the line's free space by grow ratio and, without Wraps, its
		-- overflow by shrink ratio weighted by size, as CSS flexbox does; SpaceAround,
		-- SpaceBetween and SpaceEvenly spread the free space around the members. The
		-- cross axis's flex Fill stretches members across the parent, or across their
		-- line with Wraps. Size constraints apply after flexing.
		local function flexOf(e, mainFlex)
			local item = e.obj:FindFirstChildOfClass("UIFlexItem")
			if item then
				local mode = item.FlexMode.Name
				if mode == "Grow" then
					return 1, 0, item
				elseif mode == "Shrink" then
					return 0, 1, item
				elseif mode == "Fill" then
					return 1, 1, item
				elseif mode == "Custom" then
					return math.max(item.GrowRatio, 0), math.max(item.ShrinkRatio, 0), item
				end
				return 0, 0, item
			end
			if mainFlex == Enum.UIFlexAlignment.Fill then
				return 1, 1, nil
			end
			return 0, 0, nil
		end
		local function arrangeList(l, origin, box, list, f)
			local vertical = l.FillDirection == Enum.FillDirection.Vertical
			local main, cross = if vertical then "Y" else "X", if vertical then "X" else "Y"
			local mainAlign = if vertical then l.VerticalAlignment else l.HorizontalAlignment
			local crossAlign = if vertical then l.HorizontalAlignment else l.VerticalAlignment
			local mainFlex = if vertical then l.VerticalFlex else l.HorizontalFlex
			local crossFlex = if vertical then l.HorizontalFlex else l.VerticalFlex
			local pad = box[main] * l.Padding.Scale + f * l.Padding.Offset
			local lines, line = {}, nil
			for _, e in list do
				e.size = sizeIn(e.obj, box, f)
				if not line or (l.Wraps and line.main + pad + e.size[main] > box[main] + 1e-6) then
					line = { members = {}, main = -pad, cross = 0 }
					table.insert(lines, line)
				end
				line.main += pad
				line.main += e.size[main]
				table.insert(line.members, e)
			end
			local function setMain(e, length)
				local v = e.size
				local sized = vector(main, math.max(0, length), v[cross])
				-- Constraints still hold a flexed member, in unscaled pixels.
				local k = f * uiScale(e.obj)
				e.size = if k > 0 then limited(e.obj, sized / k) * k else sized
			end
			for _, ln in lines do
				local free = box[main] - ln.main
				local grow, shrink = 0, 0
				for _, e in ln.members do
					e.grow, e.shrink, e.item = flexOf(e, mainFlex)
					grow += e.grow
					shrink += e.shrink * e.size[main]
				end
				if free > 1e-6 and grow > 0 then
					for _, e in ln.members do
						setMain(e, e.size[main] + free * e.grow / grow)
					end
				elseif free < -1e-6 and not l.Wraps and shrink > 0 then
					for _, e in ln.members do
						setMain(e, e.size[main] + free * e.shrink * e.size[main] / shrink)
					end
				end
				-- Place the members along the line, with any spreading of its free space.
				local used, n = -pad, #ln.members
				for _, e in ln.members do
					used += pad + e.size[main]
				end
				free = box[main] - used
				local lead, gap = align(mainAlign, free), 0
				if free > 1e-6 then
					if mainFlex == Enum.UIFlexAlignment.SpaceBetween then
						lead, gap = 0, if n > 1 then free / (n - 1) else 0
					elseif mainFlex == Enum.UIFlexAlignment.SpaceAround then
						gap = free / n
						lead = gap / 2
					elseif mainFlex == Enum.UIFlexAlignment.SpaceEvenly then
						gap = free / (n + 1)
						lead = gap
					end
				end
				local at = lead
				for i, e in ln.members do
					if i > 1 then
						at += pad + gap
					end
					e.at = at
					at += e.size[main]
					ln.cross = math.max(ln.cross, e.size[cross])
				end
				ln.main = if gap > 0 then box[main] else used
				ln.lead = lead
				if crossFlex == Enum.UIFlexAlignment.Fill and not l.Wraps then
					ln.cross = math.max(ln.cross, box[cross])
				end
			end
			local longest, total = 0, 0
			for i, ln in lines do
				longest = math.max(longest, ln.main)
				total += ln.cross + (if i > 1 then pad else 0)
			end
			local items = {}
			local offset = align(crossAlign, box[cross] - total)
			for _, ln in lines do
				for _, e in ln.members do
					local within = l.ItemLineAlignment.Name
					if e.item and e.item.ItemLineAlignment ~= Enum.ItemLineAlignment.Automatic then
						within = e.item.ItemLineAlignment.Name
					end
					if within == "Stretch" or crossFlex == Enum.UIFlexAlignment.Fill then
						local k = f * uiScale(e.obj)
						local sized = vector(main, e.size[main], ln.cross)
						e.size = if k > 0 then limited(e.obj, sized / k) * k else sized
					end
					local free = ln.cross - e.size[cross]
					local c = offset
						+ (
							if within == "Start" or within == "Stretch" then 0
							elseif within == "Center" then free / 2
							elseif within == "End" then free
							else align(crossAlign, free)
						)
					items[e.obj] = { pos = origin + vector(main, e.at, c), size = e.size }
				end
				offset += ln.cross + pad
			end
			return { items = items, content = vector(main, longest, total) }
		end
		-- A grid gives each member CellSize, filling FillDirection up to the parent's edge
		-- or FillDirectionMaxCells, from StartCorner, and aligns the block in the parent.
		local function arrangeGrid(l, origin, box, list, f)
			local cell, gap = scaled(l.CellSize, box, f), scaled(l.CellPadding, box, f)
			local horizontal = l.FillDirection == Enum.FillDirection.Horizontal
			local main = if horizontal then "X" else "Y"
			local step = cell[main] + gap[main]
			local per = if step > 0 then math.max(1, math.floor((box[main] + gap[main]) / step + 1e-6)) else math.huge
			if l.FillDirectionMaxCells > 0 then
				per = math.min(per, l.FillDirectionMaxCells)
			end
			local n = #list
			local along, lines = math.min(n, per), if n > 0 then math.ceil(n / per) else 0
			local count = if horizontal then Vector2.new(along, lines) else Vector2.new(lines, along)
			local content = Vector2.new(
				count.X * cell.X + math.max(count.X - 1, 0) * gap.X,
				count.Y * cell.Y + math.max(count.Y - 1, 0) * gap.Y
			)
			local start = origin
				+ Vector2.new(align(l.HorizontalAlignment, box.X - content.X), align(l.VerticalAlignment, box.Y - content.Y))
			local corner = l.StartCorner.Name
			local items = {}
			for k, e in list do
				local m, c = (k - 1) % per, (k - 1) // per
				local col, row = if horizontal then m else c, if horizontal then c else m
				if corner == "TopRight" or corner == "BottomRight" then
					col = count.X - 1 - col
				end
				if corner == "BottomLeft" or corner == "BottomRight" then
					row = count.Y - 1 - row
				end
				-- Constraints and UIScale override the cell's size.
				local size = sizeIn(e.obj, box, f, cell)
				items[e.obj] = { pos = start + Vector2.new(col * (cell.X + gap.X), row * (cell.Y + gap.Y)), size = size }
			end
			return { items = items, content = content, cellSize = cell, cellCount = count }
		end
		-- A table lays its visible GuiObject siblings out as rows, or as columns with the
		-- ColumnMajor MajorAxis, and their visible GuiObject children as cells, both in
		-- SortOrder. Each cell starts at the parent's size, or with FillEmptySpaceColumns
		-- and FillEmptySpaceRows at the parent's size shared among the columns and rows,
		-- and takes its UISizeConstraint; each column is as wide as its widest cell and
		-- each row as tall as its tallest, with Padding between them, and the table is
		-- aligned in the parent. A cell its MaxSize keeps smaller sits at the top left of
		-- its place. Roblox's layout guide says instead that the cells' own sizes set the
		-- table's; this follows the engine reference and its example. FillDirection is
		-- not used: MajorAxis turns siblings into columns.
		local function arrangeTable(l, origin, box, list, f)
			local rows = list
			local byName = l.SortOrder == Enum.SortOrder.Name
			local cells, count = {}, 0
			for r, e in rows do
				local row = {}
				for i, child in e.obj:GetChildren() do
					if child:IsA("GuiObject") and child.Visible then
						table.insert(row, { obj = child, i = i })
					end
				end
				table.sort(row, function(a, b)
					if byName then
						if a.obj.Name ~= b.obj.Name then
							return a.obj.Name < b.obj.Name
						end
					elseif a.obj.LayoutOrder ~= b.obj.LayoutOrder then
						return a.obj.LayoutOrder < b.obj.LayoutOrder
					end
					return a.i < b.i
				end)
				cells[r] = row
				count = math.max(count, #row)
			end
			local columnMajor = l.MajorAxis == Enum.TableMajorAxis.ColumnMajor
			-- major: the axis rows stack along; minor: the axis cells run along.
			local major, minor = if columnMajor then "X" else "Y", if columnMajor then "Y" else "X"
			local function pair(alongMinor, alongMajor)
				return if columnMajor then Vector2.new(alongMajor, alongMinor) else Vector2.new(alongMinor, alongMajor)
			end
			local base = box
			if l.FillEmptySpaceColumns then
				local columns = if columnMajor then #rows else count
				base = Vector2.new(if columns > 0 then box.X / columns else box.X, base.Y)
			end
			if l.FillEmptySpaceRows then
				local lines = if columnMajor then count else #rows
				base = Vector2.new(base.X, if lines > 0 then box.Y / lines else box.Y)
			end
			local function fitted(obj, size)
				return if f > 0 then limited(obj, size / f) * f else size
			end
			local widths, heights = {}, {}
			for r, row in cells do
				heights[r] = 0
				for j, cell in row do
					cell.size = fitted(cell.obj, base)
					widths[j] = math.max(widths[j] or 0, cell.size[minor])
					heights[r] = math.max(heights[r], cell.size[major])
				end
			end
			local pad = scaled(l.Padding, box, f)
			local total = pair(-pad[minor], -pad[major])
			for j = 1, count do
				total += pair((widths[j] or 0) + pad[minor], 0)
			end
			for r = 1, #rows do
				total += pair(0, heights[r] + pad[major])
			end
			total = total:Max(Vector2.zero)
			local start = origin
				+ Vector2.new(align(l.HorizontalAlignment, box.X - total.X), align(l.VerticalAlignment, box.Y - total.Y))
			local items = {}
			local along = 0
			for r, e in rows do
				local rowPos = start + pair(0, along)
				items[e.obj] = { pos = rowPos, size = pair(total[minor], heights[r]) }
				local across = 0
				for j, cell in cells[r] do
					local slot = pair(widths[j], heights[r])
					items[cell.obj] = { pos = rowPos + pair(across, 0), size = fitted(cell.obj, slot) }
					across += widths[j] + pad[minor]
				end
				along += heights[r] + pad[major]
			end
			return { items = items, content = total }
		end
		-- A page layout lays its members along FillDirection with Padding between them and
		-- scrolls so the current page sits where the alignment puts it in the parent.
		-- Navigation moves the scroll over TweenTime with the easing style while Animated,
		-- or at once. With Circular the pages repeat around a ring and a transition takes
		-- the shorter way. PageEnter and PageLeave fire as pages start and stop crossing
		-- the parent's box, and Stopped when an animated transition comes to rest.
		-- User input does not turn pages here.
		local pageStates = {}
		local function pageState(l)
			local st = pageStates[l]
			if not st then
				st = {}
				pageStates[l] = st
			end
			return st
		end
		local function pageRun(l, box, list, f)
			f = f or 1
			local main = if l.FillDirection == Enum.FillDirection.Vertical then "Y" else "X"
			local pad = box[main] * l.Padding.Scale + f * l.Padding.Offset
			local at = 0
			for _, e in list do
				e.size = sizeIn(e.obj, box, f)
				e.at = at
				at += e.size[main] + pad
			end
			return main, at, pad
		end
		local function currentOf(l, list)
			local st = pageState(l)
			for _, e in list do
				if e.obj == st.page then
					return e
				end
			end
			return list[1]
		end
		local function pageScroll(l, list)
			local st = pageState(l)
			local a = st.anim
			if a then
				local alpha = math.clamp((env.time() - a.t0) / a.time, 0, 1)
				local eased = game:GetService("TweenService"):GetValue(alpha, a.style, a.direction)
				return a.from + (a.to - a.from) * eased
			end
			local e = currentOf(l, list)
			return if e then e.at else 0
		end
		local function arrangePages(l, origin, box, list, f)
			local main, ring, pad = pageRun(l, box, list, f)
			local cross = if main == "X" then "Y" else "X"
			local mainAlign = if main == "Y" then l.VerticalAlignment else l.HorizontalAlignment
			local crossAlign = if main == "Y" then l.HorizontalAlignment else l.VerticalAlignment
			local current = currentOf(l, list)
			local scroll = pageScroll(l, list)
			local base = if current then align(mainAlign, box[main] - current.size[main]) else 0
			local items, longest = {}, 0
			for _, e in list do
				local rel = e.at - scroll
				if l.Circular and ring > 0 then
					rel = (rel + ring / 2) % ring - ring / 2
				end
				local c = align(crossAlign, box[cross] - e.size[cross])
				items[e.obj] = { pos = origin + vector(main, base + rel, c), size = e.size, rel = base + rel }
				longest = math.max(longest, e.size[cross])
			end
			return {
				items = items,
				content = vector(main, if #list > 0 then ring - pad else 0, longest),
				main = main,
				box = box,
			}
		end
		function arrange(l)
			local parent = l.Parent
			if not parent or not parent:IsA("GuiBase2d") then
				return { items = {}, content = Vector2.zero, cellSize = Vector2.zero, cellCount = Vector2.zero }
			end
			local origin, box, f = area(parent)
			return arrangeIn(l, origin, box, f)
		end
		-- A layout's members placed in an area.
		function arrangeIn(l, origin, box, f)
			local list = members(l)
			if l:IsA("UIGridLayout") then
				return arrangeGrid(l, origin, box, list, f)
			elseif l:IsA("UIPageLayout") then
				return arrangePages(l, origin, box, list, f)
			elseif l:IsA("UITableLayout") then
				return arrangeTable(l, origin, box, list, f)
			end
			return arrangeList(l, origin, box, list, f)
		end
		-- The pages crossing the parent's box.
		local function shownPages(l)
			local r = arrange(l)
			local shown = {}
			for obj, item in r.items do
				if r.main and item.rel + item.size[r.main] > 1e-6 and item.rel < r.box[r.main] - 1e-6 then
					shown[obj] = true
				end
			end
			return shown
		end
		local function announce(l)
			local st = pageState(l)
			local now = shownPages(l)
			local was = st.shown or {}
			for _, e in members(l) do
				if was[e.obj] and not now[e.obj] then
					host.event(l, "PageLeave"):fire(e.obj)
				end
			end
			for _, e in members(l) do
				if now[e.obj] and not was[e.obj] then
					host.event(l, "PageEnter"):fire(e.obj)
				end
			end
			st.shown = now
		end
		local animating, ticking = {}, nil
		local function tick()
			for l in animating do
				local st = pageState(l)
				local a = st.anim
				if not a or not l.Parent then
					animating[l] = nil
					continue
				end
				local done = env.time() - a.t0 >= a.time
				if done then
					st.anim = nil
					animating[l] = nil
				end
				announce(l)
				if done then
					host.event(l, "Stopped"):fire(st.page)
				end
			end
			if not next(animating) and ticking then
				ticking:Disconnect()
				ticking = nil
			end
		end
		local function turnTo(l, target)
			local list = members(l)
			local st = pageState(l)
			if st.shown == nil then
				st.shown = shownPages(l)
			end
			local parent = l.Parent
			local box, f = Vector2.zero, 1
			if parent and parent:IsA("GuiBase2d") then
				_, box, f = area(parent)
			end
			local _, ring = pageRun(l, box, list, f)
			for _, e in list do
				if e.obj == target.obj then
					target = e
				end
			end
			local from = pageScroll(l, list)
			local before = currentOf(l, list)
			st.page = target.obj
			if not before or before.obj ~= target.obj then
				host.event(l, "CurrentPage"):fire()
				host.event(l, "Changed"):fire("CurrentPage")
			end
			if l.Animated then
				local to = target.at
				if l.Circular and ring > 0 then
					to += math.round((from - to) / ring) * ring
				end
				st.anim = {
					from = from,
					to = to,
					t0 = env.time(),
					time = math.max(0.01, l.TweenTime),
					style = l.EasingStyle,
					direction = l.EasingDirection,
				}
				animating[l] = true
				if not ticking then
					ticking = heartbeat:Connect(tick)
				end
			else
				st.anim = nil
				animating[l] = nil
				announce(l)
			end
		end
		host.derive("UIPageLayout", {
			CurrentPage = {
				function(l)
					local e = currentOf(l, members(l))
					return if e then e.obj else nil
				end,
			},
		})
		method("UIPageLayout", "JumpTo", function(l, page)
			for _, e in members(l) do
				if e.obj == page then
					return turnTo(l, e)
				end
			end
			error("JumpTo expects a visible page of this layout", 2)
		end)
		method("UIPageLayout", "JumpToIndex", function(l, index)
			if type(index) ~= "number" then
				error(`Unable to cast {typeof(index)} to int`, 2)
			end
			local list = members(l)
			if #list > 0 then
				turnTo(l, list[math.floor(index) % #list + 1])
			end
		end)
		local function step(l, by)
			local list = members(l)
			local current = currentOf(l, list)
			if not current then
				return
			end
			local at = table.find(list, current) + by
			if at < 1 or at > #list then
				if not l.Circular then
					return
				end
				at = (at - 1) % #list + 1
			end
			turnTo(l, list[at])
		end
		method("UIPageLayout", "Next", function(l)
			step(l, 1)
		end)
		method("UIPageLayout", "Previous", function(l)
			step(l, -1)
		end)
		for _, name in { "PageEnter", "PageLeave", "Stopped" } do
			property("UIPageLayout", name, function(o)
				return host.event(o, name)
			end)
		end
		-- A ScrollingFrame's canvas is its CanvasSize against the window. With full set,
		-- AutomaticCanvasSize grows it on those axes to hold the children: a layout's
		-- content, or the children's extent on the canvas. Children are placed on the
		-- CanvasSize canvas, at least as large as the window, so automatic growth does
		-- not resize them. The window leaves out the gutter of a visible scroll bar
		-- whose inset is ScrollBar, or of any bar whose inset is Always.
		function bars(sf, canvas)
			local frame = layout(sf, true)
			local thick = if sf.ScrollingEnabled then sf.ScrollBarThickness else 0
			local dir = sf.ScrollingDirection.Name
			local Inset = Enum.ScrollBarInset
			local function gutter(inset, shown)
				return thick > 0 and (inset == Inset.Always or (inset == Inset.ScrollBar and shown))
			end
			local v = gutter(sf.VerticalScrollBarInset, dir ~= "X" and canvas.Y > frame.Y)
			local h = gutter(sf.HorizontalScrollBarInset, dir ~= "Y" and canvas.X > frame.X)
			return frame - Vector2.new(if v then thick else 0, if h then thick else 0)
		end
		function canvasOf(sf, full)
			local frame = layout(sf, true)
			local canvas = resolve(sf.CanvasSize, bars(sf, resolve(sf.CanvasSize, frame)))
			local auto = sf.AutomaticCanvasSize.Name
			if not full or auto == "None" then
				return canvas
			end
			local l = sf:FindFirstChildWhichIsA("UIGridStyleLayout")
			local extent = Vector2.zero
			-- The canvas holds its UIPadding too.
			local tl, br = padding(sf, canvas, factorOf(sf))
			if l then
				extent = arrange(l).content + tl + br
			else
				local origin = layout(sf, false) - sf.CanvasPosition
				for _, child in sf:GetChildren() do
					if child:IsA("GuiObject") and child.Visible then
						extent = extent:Max(layout(child, false) - origin + layout(child, true))
					end
				end
				extent += br
			end
			return Vector2.new(
				if auto ~= "Y" then math.max(canvas.X, extent.X) else canvas.X,
				if auto ~= "X" then math.max(canvas.Y, extent.Y) else canvas.Y
			)
		end
		do
			local rawLayout, rawArea, rawArrange, rawCanvas, rawSize = layout, area, arrange, canvasOf, sizeIn
			layout = reading(memoized("layout", rawLayout))
			area = reading(memoized("area", rawArea))
			arrange = reading(memoized("arrange", rawArrange))
			canvasOf = reading(memoized("canvas", rawCanvas))
			sizeIn = function(obj, box, f, given)
				if memo.depth == 0 then
					return rawSize(obj, box, f, given)
				end
				local slot = memo.cache[memo.ctx]
				if not slot then
					slot = {}
					memo.cache[memo.ctx] = slot
				end
				local sizes = slot.sizes
				if not sizes then
					sizes = {}
					slot.sizes = sizes
				end
				local hit = sizes[obj]
				if hit and hit.box == box and hit.f == f and hit.given == given then
					return hit.r
				end
				local r = rawSize(obj, box, f, given)
				sizes[obj] = { box = box, f = f, given = given, r = r }
				return r
			end
		end
		host.derive("UIGridStyleLayout", {
			AbsoluteContentSize = {
				function(l)
					host.limit("approximateLayout")
					return arrange(l).content
				end,
			},
		})
		host.derive("UIGridLayout", {
			AbsoluteCellSize = {
				function(l)
					host.limit("approximateLayout")
					local parent = l.Parent
					if not (parent and parent:IsA("GuiBase2d")) then
						return Vector2.new(l.CellSize.X.Offset, l.CellSize.Y.Offset)
					end
					return arrange(l).cellSize
				end,
			},
			AbsoluteCellCount = {
				function(l)
					host.limit("approximateLayout")
					return arrange(l).cellCount
				end,
			},
		})
		host.derive("ScrollingFrame", {
			AbsoluteCanvasSize = {
				function(sf)
					host.limit("approximateLayout")
					return canvasOf(sf, true)
				end,
			},
			AbsoluteWindowSize = {
				function(sf)
					host.limit("approximateLayout")
					return bars(sf, canvasOf(sf, true))
				end,
			},
		})
		-- Layouts are laid out every frame, as on each render step, so they apply at once.
		method("UIGridStyleLayout", "ApplyLayout", function() end)
		-- On clients, which render, AbsoluteContentSize fires its changed signals on the
		-- frame after the layout's content changes. Heartbeat is connected only while a
		-- client holds a layout, so other runs keep skipping idle frames.
		do
			local watched, conn = {}, nil
			local function step()
				for l, last in watched do
					if host.isDestroyed(l) or not l:FindFirstAncestorOfClass("DataModel") then
						watched[l] = nil
					elseif l.Parent and l.Parent:IsA("GuiBase2d") then
						local now = arrange(l).content
						if now ~= last then
							host.event(l, "AbsoluteContentSize"):fire()
							host.event(l, "Changed"):fire("AbsoluteContentSize")
						end
						watched[l] = now
					end
				end
				if not next(watched) and conn then
					conn:Disconnect()
					conn = nil
				end
			end
			-- Before its first layout a layout's content is empty.
			local function watch(l)
				local root = l:FindFirstAncestorOfClass("DataModel")
				if root and root ~= game and watched[l] == nil then
					watched[l] = Vector2.zero
					conn = conn or heartbeat:Connect(step)
				end
			end
			host.watchChanges(function(o, key)
				if key ~= "Parent" then
					return
				end
				if o:IsA("UIGridStyleLayout") then
					watch(o)
				elseif o:IsA("GuiBase2d") or o:IsA("BasePlayerGui") then
					for _, d in o:GetDescendants() do
						if d:IsA("UIGridStyleLayout") then
							watch(d)
						end
					end
				end
			end)
		end
	end
	method("BasePart", "GetVelocityAtPosition", function(p, point)
		return p.AssemblyLinearVelocity + p.AssemblyAngularVelocity:Cross(point - p.AssemblyCenterOfMass)
	end)
	local overrides = {}
	-- The dynamics world sets an assembly's angular velocity without replicating it.
	function host.setSpin(o, v)
		overrides[o] = overrides[o] or {}
		overrides[o].AssemblyAngularVelocity = v
	end
	-- PreferredInput follows the devices a client has, as Roblox documents: Touch
	-- with touch and no keyboard, mouse or gamepad, Gamepad with a gamepad and no
	-- keyboard or mouse, and KeyboardAndMouse when a keyboard or mouse appears on a
	-- client that preferred Touch.
	host.inputMethods = { TouchEnabled = true, KeyboardEnabled = true, MouseEnabled = true, GamepadEnabled = true }
	function host.preferTouch(o)
		local P = Enum.PreferredInput
		local keys = o.KeyboardEnabled or o.MouseEnabled
		local want
		if o.TouchEnabled and not keys and not o.GamepadEnabled then
			want = P.Touch
		elseif not keys and o.GamepadEnabled and o.PreferredInput ~= P.Gamepad then
			want = P.Gamepad
		elseif o.PreferredInput == P.Touch then
			want = if keys then P.KeyboardAndMouse else P.Gamepad
		end
		if want and o.PreferredInput ~= want then
			o.PreferredInput = want
		end
	end
	function host.deviceWrite(o, k, v)
		if k == "PredictionMode" then
			error("Unable to assign property PredictionMode. Use RunService:SetPredictionMode", 0)
		end
		if k == "HasRobloxSubscription" and o.ClassName == "Player" then
			error("Unable to assign property HasRobloxSubscription. Property is read only", 0)
		end
		-- IgnoreGuiInset is whether ScreenInsets leaves the core UI safe area. Setting it
		-- false restores that area; true leaves it for the device safe area.
		if k == "IgnoreGuiInset" and o.ClassName == "ScreenGui" then
			if type(v) ~= "boolean" then
				error(`Unable to assign property IgnoreGuiInset. bool expected, got {typeof(v)}`, 0)
			end
			local A = Enum.ScreenInsets
			if not v then
				o.ScreenInsets = A.CoreUISafeInsets
			elseif o.ScreenInsets == A.CoreUISafeInsets then
				o.ScreenInsets = A.DeviceSafeInsets
			end
			return true
		end
		if k == "AssemblyAngularVelocity" and o:IsA("BasePart") then
			assert(typeof(v) == "Vector3", "Expected angular velocity")
			overrides[o] = overrides[o] or {}
			overrides[o][k] = v
			if host.replicate then
				host.replicate(o, k)
			end
			return true
		end
		if device[k] ~= nil and o.ClassName == "UserInputService" then
			overrides[o] = overrides[o] or {}
			overrides[o][k] = v
			if host.inputMethods[k] then
				host.preferTouch(o)
			end
			return true
		end
	end
	-- GetTextBoundsParams starts with Roblox's defaults.
	local TEXT_PARAMS = {
		Text = "",
		Size = 20,
		Width = 0,
		Font = Font.new("rbxasset://fonts/families/SourceSansPro.json"),
		RichText = false,
	}
	function host.default(obj, k)
		if overrides[obj] and overrides[obj][k] ~= nil then
			return overrides[obj][k]
		end
		if k == "PredictionMode" then
			return host.predictionMode(obj)
		end
		if k == "IgnoreGuiInset" and obj.ClassName == "ScreenGui" then
			return obj.ScreenInsets ~= Enum.ScreenInsets.CoreUISafeInsets
		end
		if k == "TopbarInset" and obj.ClassName == "GuiService" then
			return host.screenAreas()[Enum.ScreenInsets.TopbarSafeInsets]
		end
		if (k == "Neutral" or k == "TeamColor") and obj.ClassName == "Player" then
			local ok, v = pcall(host.rawGet, obj, k)
			if ok then
				return v
			end
			return if k == "Neutral" then true else BrickColor.White()
		end
		if k == "LocaleId" and (obj.ClassName == "Player" or obj.ClassName == "Translator") then
			local ok, v = pcall(host.rawGet, obj, k)
			return if ok then v else "en-us"
		end
		if k == "MembershipType" and obj.ClassName == "Player" then
			return headless.memberships[obj.UserId] or Enum.MembershipType.None
		end
		if k == "HasRobloxSubscription" and obj.ClassName == "Player" then
			local info = (headless.robloxSubscriptions or {})[(host.original(obj) or obj).UserId]
			return info ~= nil and info.IsSubscribed == true
		end
		if k == "PartyId" and obj.ClassName == "Player" then
			return partyOf(obj.UserId)
		end
		if (k == "RobloxLocaleId" or k == "SystemLocaleId") and obj.ClassName == "LocalizationService" then
			return "en-us"
		end
		if k == "MenuIsOpen" and obj.ClassName == "GuiService" then
			return false
		end
		if k == "AllScopes" and obj.ClassName == "DataStoreOptions" then
			local ok, v = pcall(host.rawGet, obj, k)
			return ok and v
		end
		if k == "MoveDirection" and obj.ClassName == "Humanoid" then
			return Vector3.zero
		end
		if k == "FloorMaterial" and obj.ClassName == "Humanoid" then
			return Enum.Material.Air
		end
		if k == "TimeLength" and obj.ClassName == "Sound" then
			local seconds = (headless.soundLengths or {})[obj.SoundId]
			if not seconds then
				host.limit("missingSoundLength")
			end
			return seconds or 0
		end
		if k == "IsPlaying" and obj.ClassName == "Sound" then
			return obj.Playing
		end
		if k == "AssemblyMass" and obj:IsA("BasePart") then
			return (host.assemblyMass(obj))
		end
		if k == "AssemblyCenterOfMass" and obj:IsA("BasePart") then
			host.limit("estimatedMass")
			local _, center = host.assemblyMass(obj)
			return center
		end
		if k == "AssemblyAngularVelocity" and obj:IsA("BasePart") then
			return Vector3.zero
		end
		if k == "ViewportSize" and obj.ClassName == "Camera" then
			-- The server's camera draws nothing and stays 1 by 1.
			return headless.viewport or if host.contextOf(obj) then Vector2.new(1280, 720) else Vector2.one
		end
		if (k == "AbsoluteSize" or k == "AbsolutePosition") and obj:IsA("GuiBase2d") then
			host.limit("approximateLayout")
			return layout(obj, k == "AbsoluteSize")
		end
		if k == "RequestQueueSize" and obj.ClassName == "ContentProvider" then
			return if host.contentQueue then host.contentQueue(obj) else 0
		end
		if k == "CreatorType" and obj.ClassName == "DataModel" then
			return headless.creatorType or Enum.CreatorType.User
		end
		if k == "CreatorId" and obj.ClassName == "DataModel" then
			return headless.creatorId or 0
		end
		if device[k] ~= nil and obj.ClassName == "UserInputService" then
			return device[k]
		end
		if k == "Enabled" and host.rawGet(obj, "ClassName") == "WeldConstraint" then
			local ok, v = pcall(host.rawGet, obj, k)
			return if ok then v else true
		end
		if TEXT_PARAMS[k] ~= nil and host.rawGet(obj, "ClassName") == "GetTextBoundsParams" then
			local ok, v = pcall(host.rawGet, obj, k)
			return if ok then v else TEXT_PARAMS[k]
		end
	end
	method("PolicyService", "GetPolicyInfoForPlayerAsync", function(_, p)
		local policy = (headless.policies or {})[p.UserId]
		if not policy then
			host.limit("missingPolicy")
			error("No policy fixture for user " .. p.UserId, 2)
		end
		return table.clone(policy)
	end)
	method("UserInputService", "GetLastInputType", function()
		return Enum.UserInputType.Keyboard
	end)
	-- Screen coordinates, above the inset that mouse input positions are below.
	method("UserInputService", "GetMouseLocation", function()
		return (headless.mouseLocation or Vector2.zero) + host.guiInset()
	end)
	local function product(_, id, kind)
		local products = headless.products or {}
		local value = products[id]
		if not value then
			host.limit("missingProduct")
			error("Missing product fixture " .. tostring(id), 2)
		end
		return table.clone(value)
	end
	-- Purchase prompts never reach Roblox. Each one is appended to headless.purchasePrompts
	-- and answered on the next resumption point by headless.purchase: true buys, false or
	-- nil closes the prompt, and a function(player, kind, id) decides per prompt, with kind
	-- "Product", "GamePass" or "Asset". Passes and assets go to headless.ownedGamePasses
	-- and headless.ownedAssets. Product receipts go to ProcessReceipt and headless.receipts.
	headless.purchasePrompts, headless.receipts = {}, {}
	headless.ownedGamePasses, headless.ownedAssets = {}, {}
	local pendingReceipts, purchases = {}, 0
	local function owns(list, userId, id)
		return (list[userId] or {})[id] == true
	end
	local function grant(list, userId, id)
		list[userId] = list[userId] or {}
		list[userId][id] = true
	end
	local function serverPlayer(p)
		assert(typeof(p) == "Instance" and p:IsA("Player"), "Expected a Player")
		return host.original(p) or p
	end
	local function answer(player, kind, id)
		local rule = headless.purchase
		if type(rule) == "function" then
			return rule(player, kind, id) == true
		end
		return rule == true
	end
	-- Finished events fire on the server and on the buyer's client.
	local function finished(player, key, ...)
		game:GetService("MarketplaceService")[key]:fire(...)
		local copy = host.clientCopy(player, player)
		if copy then
			local args = table.pack(...)
			if args[1] == player then
				args[1] = copy
			end
			copy.Parent.Parent:GetService("MarketplaceService")[key]:fire(table.unpack(args, 1, args.n))
		end
	end
	-- Receipt handlers bound with BindReceiptHandler, by ReceiptType: a catch-all
	-- and one per developer product ID. A product receipt goes to its filtered
	-- handler, then the catch-all, then ProcessReceipt; a transfer receipt only to
	-- a bound handler, and it waits while there is none.
	local bound = {}
	local function handlerFor(receipt)
		local list = bound[receipt.ReceiptType]
		return list and ((receipt.ProductId and list.products[receipt.ProductId]) or list.all)
	end
	-- Unresolved receipts are offered again when the user buys another product or rejoins.
	local function processReceipts(userId)
		local market = game:GetService("MarketplaceService")
		local list = pendingReceipts[userId] or {}
		pendingReceipts[userId] = nil
		for _, receipt in list do
			local handler = handlerFor(receipt)
			local product = receipt.ReceiptType == Enum.ReceiptType.DeveloperProduct
			local fn = if handler then handler.fn elseif product then host.callbackOf(market, "ProcessReceipt") else nil
			local record = { receipt = receipt }
			table.insert(headless.receipts, record)
			if not fn then
				if product then
					record.decision = "auto"
				else
					pendingReceipts[userId] = pendingReceipts[userId] or {}
					table.insert(pendingReceipts[userId], receipt)
				end
				continue
			end
			local info = table.clone(receipt)
			if not handler then
				info.ReceiptType = nil
			end
			local done = if handler then Enum.ReceiptDecision.Processed else Enum.ProductPurchaseDecision.PurchaseGranted
			env.task.spawn(function()
				local ok, decision = pcall(fn, info)
				record.decision = if ok then decision else nil
				record.error = if ok then nil else decision
				if decision ~= done then
					pendingReceipts[userId] = pendingReceipts[userId] or {}
					table.insert(pendingReceipts[userId], receipt)
				end
			end)
		end
	end
	method("MarketplaceService", "BindReceiptHandler", function(market, kind, fn, filter)
		if market ~= game:GetService("MarketplaceService") then
			error("BindReceiptHandler can only be called from the server", 2)
		elseif typeof(kind) ~= "EnumItem" or kind.EnumType ~= Enum.ReceiptType then
			error(`Unable to cast {typeof(kind)} to ReceiptType`, 2)
		elseif type(fn) ~= "function" then
			error(`Unable to cast {typeof(fn)} to function`, 2)
		elseif filter ~= nil and type(filter) ~= "table" then
			error(`Unable to cast {typeof(filter)} to Array`, 2)
		elseif filter ~= nil and kind ~= Enum.ReceiptType.DeveloperProduct then
			error(`A filter is not supported for {kind.Name} receipts`, 2)
		end
		bound[kind] = bound[kind] or { products = {} }
		local list = bound[kind]
		local ids = {}
		for _, id in filter or {} do
			id = tonumber(id)
			if not id then
				error("The filter must be an array of product IDs", 2)
			elseif list.products[id] then
				error(`A receipt handler is already bound for {kind.Name} product {id}`, 2)
			end
			table.insert(ids, id)
		end
		if filter == nil and list.all then
			error(`A catch-all receipt handler is already bound for {kind.Name}`, 2)
		end
		local handler = { fn = fn }
		if filter == nil then
			list.all = handler
		end
		for _, id in ids do
			list.products[id] = handler
		end
		local connection = { Connected = true }
		function connection:Disconnect()
			self.Connected = false
			if list.all == handler then
				list.all = nil
			end
			for _, id in ids do
				if list.products[id] == handler then
					list.products[id] = nil
				end
			end
		end
		return connection
	end)
	function host.retryReceipts(player)
		processReceipts(player.UserId)
	end
	local function prompt(kind, key, buy)
		return function(_, p, id)
			local player = serverPlayer(p)
			table.insert(headless.purchasePrompts, { player = player, userId = player.UserId, kind = kind, id = id })
			env.task.defer(function()
				local bought = player.Parent == game:GetService("Players") and buy(player, id)
				if kind == "Product" then
					finished(player, key, player.UserId, id, bought)
				else
					finished(player, key, player, id, bought)
				end
			end)
		end
	end
	method(
		"MarketplaceService",
		"PromptProductPurchase",
		prompt("Product", "PromptProductPurchaseFinished", function(player, id)
			if not answer(player, "Product", id) then
				return false
			end
			purchases += 1
			local info = (headless.products or {})[id] or {}
			pendingReceipts[player.UserId] = pendingReceipts[player.UserId] or {}
			table.insert(pendingReceipts[player.UserId], {
				PurchaseId = string.format("headless-%d-%d", host.seed, purchases),
				PlayerId = player.UserId,
				ReceiptType = Enum.ReceiptType.DeveloperProduct,
				ProductId = id,
				PlaceIdWherePurchased = game.PlaceId,
				CurrencySpent = info.PriceInRobux or 0,
				CurrencyType = Enum.CurrencyType.Robux,
				ProductPurchaseChannel = Enum.ProductPurchaseChannel.InExperience,
			})
			processReceipts(player.UserId)
			return true
		end)
	)
	-- A developer product earned by watching a rewarded video ad, for AdService.
	function host.adReceipt(player, id)
		purchases += 1
		pendingReceipts[player.UserId] = pendingReceipts[player.UserId] or {}
		table.insert(pendingReceipts[player.UserId], {
			PurchaseId = string.format("headless-%d-%d", host.seed, purchases),
			PlayerId = player.UserId,
			ReceiptType = Enum.ReceiptType.DeveloperProduct,
			ProductId = id,
			PlaceIdWherePurchased = game.PlaceId,
			CurrencySpent = 0,
			CurrencyType = Enum.CurrencyType.Robux,
			ProductPurchaseChannel = Enum.ProductPurchaseChannel.AdReward,
		})
		processReceipts(player.UserId)
	end
	-- A developer product bundled with a commerce product, for CommerceService.
	function host.commerceReceipt(player, id)
		purchases += 1
		pendingReceipts[player.UserId] = pendingReceipts[player.UserId] or {}
		table.insert(pendingReceipts[player.UserId], {
			PurchaseId = string.format("headless-%d-%d", host.seed, purchases),
			PlayerId = player.UserId,
			ReceiptType = Enum.ReceiptType.DeveloperProduct,
			ProductId = id,
			PlaceIdWherePurchased = game.PlaceId,
			CurrencySpent = 0,
			CurrencyType = Enum.CurrencyType.Robux,
			ProductPurchaseChannel = Enum.ProductPurchaseChannel.CommerceProduct,
		})
		processReceipts(player.UserId)
	end
	function host.grantAsset(player, id)
		grant(headless.ownedAssets, player.UserId, id)
	end
	method(
		"MarketplaceService",
		"PromptGamePassPurchase",
		prompt("GamePass", "PromptGamePassPurchaseFinished", function(player, id)
			if owns(headless.ownedGamePasses, player.UserId, id) or not answer(player, "GamePass", id) then
				return false
			end
			grant(headless.ownedGamePasses, player.UserId, id)
			return true
		end)
	)
	method(
		"MarketplaceService",
		"PromptPurchase",
		prompt("Asset", "PromptPurchaseFinished", function(player, id)
			if owns(headless.ownedAssets, player.UserId, id) or not answer(player, "Asset", id) then
				return false
			end
			grant(headless.ownedAssets, player.UserId, id)
			return true
		end)
	)
	-- Robux transfers never move Robux. Each one is appended to headless.robuxTransfers
	-- and settles when headless.robuxTransfer is true, or a function(sender,
	-- receiverUserId, amount) returns true; then both users get receipts, the
	-- receiver's waiting until they join this server. The receiver gets the full amount.
	headless.robuxTransfers = {}
	local transfers = 0
	local function positive(v, name)
		local n = tonumber(v)
		if not n or n <= 0 or n % 1 ~= 0 then
			error(name .. " must be a positive integer", 3)
		end
		return n
	end
	method("MarketplaceService", "PromptRobuxTransferAsync", function(market, sender, receiverUserId, amount)
		if market ~= game:GetService("MarketplaceService") then
			error("PromptRobuxTransferAsync can only be called from the server", 2)
		elseif typeof(sender) ~= "Instance" or not sender:IsA("Player") or sender.Parent ~= players then
			error("sender must be a Player in this server", 2)
		end
		receiverUserId = positive(host.userIdOf(receiverUserId), "receiverUserId")
		amount = positive(amount, "amount")
		transfers += 1
		local id = string.format("headless-transfer-%d-%d", host.seed, transfers)
		local record = { sender = sender, senderUserId = sender.UserId, receiverUserId = receiverUserId, amount = amount, transferRequestId = id }
		table.insert(headless.robuxTransfers, record)
		env.task.wait()
		local rule = headless.robuxTransfer
		if type(rule) == "function" then
			record.settled = rule(sender, receiverUserId, amount) == true
		else
			record.settled = rule == true
		end
		if record.settled then
			for _, side in { { sender.UserId, Enum.ReceiptType.RobuxTransferSender }, { receiverUserId, Enum.ReceiptType.RobuxTransferReceiver } } do
				purchases += 1
				pendingReceipts[side[1]] = pendingReceipts[side[1]] or {}
				table.insert(pendingReceipts[side[1]], {
					PurchaseId = string.format("headless-%d-%d", host.seed, purchases),
					PlayerId = side[1],
					PlaceIdWherePurchased = game.PlaceId,
					ReceiptType = side[2],
					CurrencySpent = amount,
					TransferRequestId = id,
				})
				if players:GetPlayerByUserId(side[1]) then
					processReceipts(side[1])
				end
			end
		end
		return id
	end)
	method("MarketplaceService", "UserOwnsGamePassAsync", function(_, userId, id)
		userId = host.userIdOf(userId)
		env.task.wait()
		return owns(headless.ownedGamePasses, userId, id)
	end)
	-- Legacy passes are assets, so GamePassService reads the assets a player owns.
	method("GamePassService", "PlayerHasPass", function(_, p, id)
		if p == nil then
			error("Argument 1 missing or nil", 2)
		elseif typeof(p) ~= "Instance" or not p:IsA("Player") then
			error("Argument 1 is invalid: expected 'Player' instance type", 2)
		elseif type(id) ~= "number" then
			error(if id == nil then "Argument 2 missing or nil" else `Unable to cast {typeof(id)} to int64`, 2)
		end
		env.task.wait()
		return owns(headless.ownedAssets, serverPlayer(p).UserId, id)
	end)
	method("MarketplaceService", "PlayerOwnsAssetAsync", function(_, p, id)
		local player = serverPlayer(p)
		env.task.wait()
		return owns(headless.ownedAssets, player.UserId, id)
	end)
	-- One page listing every headless.products entry, by product ID.
	method("MarketplaceService", "GetDeveloperProductsAsync", function()
		env.task.wait()
		local ids, page = {}, {}
		for id in headless.products or {} do
			table.insert(ids, id)
		end
		table.sort(ids)
		for _, id in ids do
			local info = table.clone(headless.products[id])
			info.ProductId = info.ProductId or id
			table.insert(page, info)
		end
		local pages = { IsFinished = true }
		function pages:GetCurrentPage()
			return table.clone(page)
		end
		function pages:AdvanceToNextPageAsync()
			error("No pages to advance to.", 2)
		end
		return pages
	end)
	method("MarketplaceService", "GetProductInfo", product)
	method("MarketplaceService", "GetProductInfoAsync", product)
	-- Ranking and recommendations, from headless.rankProducts, a function(player,
	-- identifiers) returning them in order (input order by default), and
	-- headless.recommendedProducts, a list of identifiers or a function(player,
	-- infoTypes) returning one (none by default). Each DataModel may call them 10 and
	-- 5 times a minute, as Roblox throttles.
	local calls = {}
	local function throttle(market, name, limit)
		local now = env.time()
		calls[market] = calls[market] or {}
		local list = calls[market][name] or {}
		calls[market][name] = list
		while list[1] and now - list[1] >= 60 do
			table.remove(list, 1)
		end
		if #list >= limit then
			error(`{name} is throttled: at most {limit} requests per minute`, 3)
		end
		table.insert(list, now)
	end
	local RANKABLE = { [Enum.InfoType.GamePass] = true, [Enum.InfoType.Product] = true }
	local function identifier(item, i)
		if type(item) ~= "table" or not RANKABLE[item.InfoType] or type(item.Id) ~= "number" then
			error(`product identifier {i} needs an InfoType of GamePass or Product and a numeric Id`, 3)
		end
		return { InfoType = item.InfoType, Id = item.Id }
	end
	local function ranked(list)
		local out = {}
		for _, item in list do
			local info = (headless.products or {})[item.Id]
			if info then
				table.insert(out, { ProductIdentifier = item, ProductInfo = table.clone(info) })
			else
				host.limit("missingProduct")
			end
		end
		return out
	end
	local function marketPlayer(market)
		local me = market.Parent:GetService("Players").LocalPlayer
		return if me then host.original(me) or me else nil
	end
	method("MarketplaceService", "RankProductsAsync", function(market, items)
		if type(items) ~= "table" or #items > 50 then
			error("RankProductsAsync takes an array of up to 50 product identifiers", 2)
		end
		local list = {}
		for i, item in items do
			list[i] = identifier(item, i)
		end
		throttle(market, "RankProductsAsync", 10)
		env.task.wait()
		if type(headless.rankProducts) == "function" then
			list = headless.rankProducts(marketPlayer(market), list)
		end
		return ranked(list)
	end)
	method("MarketplaceService", "RecommendTopProductsAsync", function(market, infoTypes)
		local wanted = {}
		for i, kind in if type(infoTypes) == "table" then infoTypes else error("infoTypes must be an array", 2) do
			if not RANKABLE[kind] then
				error(`infoTypes[{i}] must be InfoType.GamePass or InfoType.Product`, 2)
			end
			wanted[kind] = true
		end
		throttle(market, "RecommendTopProductsAsync", 5)
		env.task.wait()
		local source = headless.recommendedProducts or {}
		if type(source) == "function" then
			source = source(marketPlayer(market), table.clone(infoTypes))
		end
		local list = {}
		for i, item in source do
			item = identifier(item, i)
			if wanted[item.InfoType] and #list < 50 then
				table.insert(list, item)
			end
		end
		return ranked(list)
	end)
	-- Bulk purchases of avatar items, from the server, answered by headless.purchase
	-- with kind "Bulk" and the line items. A completed purchase lists each item as
	-- Success, or AlreadyOwned; an aborted one lists none.
	local BULK_TYPES = { [Enum.MarketplaceProductType.AvatarAsset] = true, [Enum.MarketplaceProductType.AvatarBundle] = true }
	method("MarketplaceService", "PromptBulkPurchase", function(market, p, lineItems, options)
		if market ~= game:GetService("MarketplaceService") then
			error("PromptBulkPurchase can only be called from the server", 2)
		end
		local player = serverPlayer(p)
		if type(lineItems) ~= "table" or #lineItems == 0 or #lineItems > 20 then
			error("PromptBulkPurchase takes 1 to 20 line items", 2)
		end
		local items = {}
		for i, item in lineItems do
			if type(item) ~= "table" or not BULK_TYPES[item.Type] or type(item.Id) ~= "string" then
				error(`line item {i} needs a MarketplaceProductType Type and a string Id`, 2)
			end
			local purchaseOptions = item.PurchaseOptions
			if purchaseOptions ~= nil then
				if type(purchaseOptions) ~= "table" or #purchaseOptions > 1 then
					error(`line item {i} can have only one PurchaseOptions entry`, 2)
				elseif purchaseOptions[1] and purchaseOptions[1].Type ~= Enum.PurchaseOption.Permanent then
					error(`line item {i}: only PurchaseOption.Permanent is accepted`, 2)
				end
			end
			items[i] = { Type = item.Type, Id = item.Id }
		end
		table.insert(headless.purchasePrompts, { player = player, userId = player.UserId, kind = "Bulk", id = items })
		env.task.defer(function()
			local bought = player.Parent == players and answer(player, "Bulk", items)
			local spent, results = 0, {}
			for _, item in items do
				local list = if item.Type == Enum.MarketplaceProductType.AvatarAsset
					then headless.ownedAssets
					else headless.ownedBundles
				local id = tonumber(item.Id)
				local status = Enum.MarketplaceItemPurchaseStatus.Success
				if owns(list, player.UserId, id) then
					status = Enum.MarketplaceItemPurchaseStatus.AlreadyOwned
				elseif bought then
					grant(list, player.UserId, id)
					spent += ((headless.products or {})[id] or {}).PriceInRobux or 0
				end
				if bought then
					table.insert(results, { type = item.Type, id = item.Id, status = status })
				end
			end
			local status = if bought
				then Enum.MarketplaceBulkPurchasePromptStatus.Completed
				else Enum.MarketplaceBulkPurchasePromptStatus.Aborted
			finished(player, "PromptBulkPurchaseFinished", player, status, { RobuxSpent = spent, Items = results })
		end)
	end)
	-- Premium: Player.MembershipType comes from headless.memberships[userId] (None by
	-- default). A bought PromptPremiumPurchase makes the user Premium and fires
	-- Players.PlayerMembershipChanged on the server; PromptPremiumPurchaseFinished
	-- fires on the player's client when the prompt closes.
	headless.memberships = {}
	method("MarketplaceService", "PromptPremiumPurchase", function(_, p)
		local player = serverPlayer(p)
		table.insert(headless.purchasePrompts, { player = player, userId = player.UserId, kind = "Premium" })
		env.task.defer(function()
			if player.Parent ~= players then
				return
			end
			if player.MembershipType ~= Enum.MembershipType.Premium and answer(player, "Premium", nil) then
				headless.memberships[player.UserId] = Enum.MembershipType.Premium
				players.PlayerMembershipChanged:fire(player)
			end
			local copy = host.clientCopy(player, player)
			if copy then
				host.onClient(player, function()
					copy.Parent.Parent:GetService("MarketplaceService").PromptPremiumPurchaseFinished:fire()
				end)
			end
		end)
	end)
	-- Prompts whose outcome Roblox does not report: they are recorded, and the client
	-- may only prompt its own player.
	local function promptedPlayer(market, p, name)
		local player = serverPlayer(p)
		local me = market.Parent:GetService("Players").LocalPlayer
		if me and p ~= me then
			error(`{name} can only prompt the local player from a client`, 3)
		end
		return player
	end
	local vipOpen = {}
	method("MarketplaceService", "PromptVIPServerPurchase", function(market, p)
		local player = promptedPlayer(market, p, "PromptVIPServerPurchase")
		if vipOpen[player] then
			return
		end
		vipOpen[player] = true
		table.insert(headless.purchasePrompts, { player = player, userId = player.UserId, kind = "VIPServer" })
		env.task.defer(function()
			vipOpen[player] = nil
		end)
	end)
	headless.openedShops = {}
	method("MarketplaceService", "OpenShop", function(market, p)
		local player = promptedPlayer(market, p, "OpenShop")
		table.insert(headless.openedShops, { player = player, userId = player.UserId })
	end)
	-- The platform-wide Roblox subscription, from headless.robloxSubscriptions[userId]:
	-- IsSubscribed, IsOriginExperience and StartTime, which is left out unless
	-- IsOriginExperience is true.
	method("MarketplaceService", "GetRobloxSubscriptionDetailsAsync", function(_, p)
		local player = serverPlayer(p)
		env.task.wait()
		local info = (headless.robloxSubscriptions or {})[player.UserId] or {}
		local origin = info.IsOriginExperience == true
		return {
			IsSubscribed = info.IsSubscribed == true,
			IsOriginExperience = origin,
			StartTime = if origin then info.StartTime else nil,
		}
	end)
	-- Subscriptions come from headless.subscriptions[subscriptionId], the product info
	-- table, and headless.userSubscriptions[userId][subscriptionId], a table with
	-- SubscriptionState and optional NextRenewTime, ExpireTime, ExpirationDetails and
	-- PaymentHistory. A purchase through PromptSubscriptionPurchase subscribes the user
	-- for a month from now with one paid cycle. Bundles go to headless.ownedBundles.
	headless.userSubscriptions, headless.ownedBundles = {}, {}
	local function fromClient(service)
		local root = service:FindFirstAncestorOfClass("DataModel")
		return root ~= nil and root ~= game
	end
	local function serverOnly(service, name)
		if fromClient(service) then
			error(`{name} can only be called from the server`, 3)
		end
	end
	local function subscriptionId(id)
		if type(id) ~= "string" then
			error(`Unable to cast {typeof(id)} to string`, 3)
		end
		return id
	end
	local function subscription(p, id)
		local player = serverPlayer(p)
		return (headless.userSubscriptions[player.UserId] or {})[id], player
	end
	local ACTIVE = {
		[Enum.SubscriptionState.SubscribedWillRenew] = true,
		[Enum.SubscriptionState.SubscribedWillNotRenew] = true,
		[Enum.SubscriptionState.SubscribedRenewalPaymentPending] = true,
	}
	local function stateOf(record)
		return if record then record.SubscriptionState or Enum.SubscriptionState.SubscribedWillRenew
			else Enum.SubscriptionState.NeverSubscribed
	end
	-- The same day next month, or that month's last day.
	local function addMonth(date)
		local t = date:ToUniversalTime()
		local year, month = t.Year + (if t.Month == 12 then 1 else 0), t.Month % 12 + 1
		local leap = year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)
		local days = ({ 31, if leap then 29 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 })[month]
		return env.DateTime.fromUniversalTime(year, month, math.min(t.Day, days), t.Hour, t.Minute, t.Second, t.Millisecond)
	end
	method("MarketplaceService", "GetSubscriptionProductInfoAsync", function(service, id)
		subscriptionId(id)
		if not fromClient(service) then
			error("GetSubscriptionProductInfoAsync can only be called from the client", 2)
		end
		env.task.wait()
		local info = (headless.subscriptions or {})[id]
		if not info then
			host.limit("missingSubscription")
			error("Missing subscription fixture " .. id, 2)
		end
		return table.clone(info)
	end)
	method("MarketplaceService", "GetUserSubscriptionStatusAsync", function(_, p, id)
		subscriptionId(id)
		local record = subscription(p, id)
		env.task.wait()
		local state = stateOf(record)
		return {
			IsSubscribed = ACTIVE[state] == true,
			IsRenewing = state == Enum.SubscriptionState.SubscribedWillRenew
				or state == Enum.SubscriptionState.SubscribedRenewalPaymentPending,
		}
	end)
	method("MarketplaceService", "GetUserSubscriptionDetailsAsync", function(service, p, id)
		serverOnly(service, "GetUserSubscriptionDetailsAsync")
		subscriptionId(id)
		local record = subscription(p, id)
		env.task.wait()
		local details = { SubscriptionState = stateOf(record) }
		for _, key in { "NextRenewTime", "ExpireTime", "ExpirationDetails" } do
			details[key] = record and record[key]
		end
		return details
	end)
	-- Payment history covers the last 365 days, most recent cycle first.
	method("MarketplaceService", "GetUserSubscriptionPaymentHistoryAsync", function(service, p, id)
		serverOnly(service, "GetUserSubscriptionPaymentHistoryAsync")
		subscriptionId(id)
		local record = subscription(p, id)
		env.task.wait()
		local since, list = env.DateTime.now().UnixTimestamp - 365 * 86400, {}
		for _, entry in if record then record.PaymentHistory or {} else {} do
			if entry.CycleEndTime.UnixTimestamp >= since then
				table.insert(list, table.clone(entry))
			end
		end
		table.sort(list, function(a, b)
			return a.CycleStartTime.UnixTimestamp > b.CycleStartTime.UnixTimestamp
		end)
		return list
	end)
	method(
		"MarketplaceService",
		"PromptSubscriptionPurchase",
		prompt("Subscription", "PromptSubscriptionPurchaseFinished", function(player, id)
			subscriptionId(id)
			local list = headless.userSubscriptions[player.UserId] or {}
			if ACTIVE[stateOf(list[id])] or not answer(player, "Subscription", id) then
				return false
			end
			local now = env.DateTime.now()
			local renew = addMonth(now)
			list[id] = {
				SubscriptionState = Enum.SubscriptionState.SubscribedWillRenew,
				NextRenewTime = renew,
				PaymentHistory = {
					{ CycleStartTime = now, CycleEndTime = renew, PaymentStatus = Enum.SubscriptionPaymentStatus.Paid },
				},
			}
			headless.userSubscriptions[player.UserId] = list
			env.task.defer(function()
				players.UserSubscriptionStatusChanged:fire(player, id)
			end)
			return true
		end)
	)
	-- A cancel prompt is answered by headless.purchase with kind "CancelSubscription":
	-- true cancels a renewing subscription, which runs until its renewal time and then
	-- ends, firing Players.UserSubscriptionStatusChanged.
	method("MarketplaceService", "PromptCancelSubscription", function(_, p, id)
		subscriptionId(id)
		local player = serverPlayer(p)
		table.insert(
			headless.purchasePrompts,
			{ player = player, userId = player.UserId, kind = "CancelSubscription", id = id }
		)
		env.task.defer(function()
			local record = (headless.userSubscriptions[player.UserId] or {})[id]
			local state = stateOf(record)
			local renewing = state == Enum.SubscriptionState.SubscribedWillRenew
				or state == Enum.SubscriptionState.SubscribedRenewalPaymentPending
			if player.Parent == players and renewing and answer(player, "CancelSubscription", id) then
				record.SubscriptionState = Enum.SubscriptionState.SubscribedWillNotRenew
				record.ExpireTime, record.NextRenewTime = record.NextRenewTime or record.ExpireTime, nil
				players.UserSubscriptionStatusChanged:fire(player, id)
			end
		end)
	end)
	-- The Roblox subscription prompt is answered by headless.purchase with kind
	-- "RobloxSubscription". Subscribing sets headless.robloxSubscriptions[userId], with
	-- this experience as the origin, and so Player.HasRobloxSubscription.
	method("MarketplaceService", "PromptRobloxSubscriptionPurchase", function(_, p)
		local player = serverPlayer(p)
		table.insert(headless.purchasePrompts, { player = player, userId = player.UserId, kind = "RobloxSubscription" })
		env.task.defer(function()
			if player.Parent ~= players then
				return
			end
			local subs = headless.robloxSubscriptions or {}
			headless.robloxSubscriptions = subs
			local current = subs[player.UserId]
			local tried = not (current and current.IsSubscribed) and answer(player, "RobloxSubscription", nil)
			if tried then
				subs[player.UserId] = { IsSubscribed = true, IsOriginExperience = true, StartTime = env.DateTime.now() }
				host.event(player, "HasRobloxSubscription"):fire()
				for _, copy in host.replicas(player) do
					host.event(copy, "HasRobloxSubscription"):fire()
				end
			end
			finished(player, "PromptRobloxSubscriptionPurchaseFinished", player, tried)
		end)
	end)
	method(
		"MarketplaceService",
		"PromptBundlePurchase",
		prompt("Bundle", "PromptBundlePurchaseFinished", function(player, id)
			if owns(headless.ownedBundles, player.UserId, id) or not answer(player, "Bundle", id) then
				return false
			end
			grant(headless.ownedBundles, player.UserId, id)
			return true
		end)
	)
	method("MarketplaceService", "PlayerOwnsBundleAsync", function(_, p, id)
		local player = serverPlayer(p)
		if tonumber(id) == nil then
			error(`Unable to cast {typeof(id)} to int64`, 2)
		end
		env.task.wait()
		return owns(headless.ownedBundles, player.UserId, tonumber(id))
	end)
	-- Price levels come from headless.priceLevels[userId], 100 when not given.
	method("MarketplaceService", "GetUsersPriceLevelsAsync", function(_, ids)
		if type(ids) == "table" then
			ids = table.clone(ids)
			for i, v in ids do
				ids[i] = host.userIdOf(v)
			end
		end
		if type(ids) ~= "table" then
			error(`Unable to cast {typeof(ids)} to Array`, 2)
		end
		env.task.wait()
		local list = {}
		for _, id in ids do
			id = tonumber(id) or error("Unable to cast value to int64", 2)
			table.insert(list, { UserId = id, PriceLevel = (headless.priceLevels or {})[id] or 100 })
		end
		return list
	end)
	-- Each client focuses at most one TextBox. CaptureFocus works on a TextBox in a
	-- client's DataModel and, as a click does, clears its text when ClearTextOnFocus
	-- is set. A focused box takes keyboard input: InputBegan reports it as processed
	-- and bound actions do not run, and Return releases it as submitted. FocusLost
	-- from ReleaseFocus, or from another box taking focus, carries an InputObject of
	-- UserInputType None, since no input caused it.
	local focus = {}
	local function focusedBox(input)
		local box = focus[input]
		if box and not box:IsDescendantOf(input.Parent) then
			focus[input], box = nil, nil
		end
		return box
	end
	local function noInput()
		return host.inputObject(nil, {
			KeyCode = Enum.KeyCode:FromValue(0),
			UserInputType = Enum.UserInputType.None,
			UserInputState = Enum.UserInputState.None,
			Position = Vector3.zero,
			Delta = Vector3.zero,
		})
	end
	local function release(input, box, submitted, cause)
		local was = host.keyboardShown(input)
		focus[input] = nil
		box.FocusLost:fire(submitted, cause or noInput())
		input.TextBoxFocusReleased:fire(box)
		host.keyboardMoved(input, was)
	end
	local function clientInput(box)
		local world = box:FindFirstAncestorOfClass("DataModel")
		return if world and world ~= game then world:GetService("UserInputService") else nil
	end
	method("TextBox", "CaptureFocus", function(box)
		local input = clientInput(box)
		local current = input and focusedBox(input)
		if not input or current == box then
			return
		elseif current then
			release(input, current, false)
		end
		local was = host.keyboardShown(input)
		focus[input] = box
		if box.ClearTextOnFocus then
			box.Text = ""
		end
		box.Focused:fire()
		input.TextBoxFocused:fire(box)
		host.keyboardMoved(input, was)
	end)
	method("TextBox", "ReleaseFocus", function(box, submitted)
		local input = clientInput(box)
		if input and focusedBox(input) == box then
			release(input, box, submitted == true)
		end
	end)
	method("TextBox", "IsFocused", function(box)
		local input = clientInput(box)
		return input ~= nil and focusedBox(input) == box
	end)
	method("UserInputService", "GetFocusedTextBox", function(s)
		return focusedBox(s)
	end)
	-- The on-screen keyboard shows while a TextBox is focused on a client that is
	-- TouchEnabled without KeyboardEnabled. Roblox does not document its size; here it
	-- spans the bottom 40% of headless.viewport. Its Return key fires the box's
	-- ReturnPressedFromOnScreenKeyboard. MouseIcon and MouseIconContent are one asset
	-- URI, kept per client.
	do
		local derive, expect = host.derivedProps.derive, host.derivedProps.expect
		local function shown(input)
			return focusedBox(input) ~= nil and input.TouchEnabled and not input.KeyboardEnabled
		end
		local function keyboard(input)
			if not shown(input) then
				return Vector2.zero, Vector2.zero
			end
			local view = headless.viewport or Vector2.new(1280, 720)
			local height = math.floor(view.Y * 0.4)
			return Vector2.new(0, view.Y - height), Vector2.new(view.X, height)
		end
		local icons = {}
		derive("UserInputService", {
			OnScreenKeyboardVisible = { shown },
			OnScreenKeyboardPosition = {
				function(input)
					return (keyboard(input))
				end,
			},
			OnScreenKeyboardSize = {
				function(input)
					return select(2, keyboard(input))
				end,
			},
			MouseIcon = {
				function(input)
					return icons[input] or ""
				end,
				function(input, v)
					icons[input] = expect("MouseIcon", "string", v)
					host.event(input, "MouseIconContent"):fire()
					host.event(input, "Changed"):fire("MouseIconContent")
				end,
			},
			MouseIconContent = {
				function(input)
					local uri = icons[input] or ""
					return if uri == "" then Content.none else Content.fromUri(uri)
				end,
				function(input, v)
					expect("MouseIconContent", "Content", v)
					if v.SourceType ~= Enum.ContentSourceType.Uri and v.SourceType ~= Enum.ContentSourceType.None then
						error("Unable to assign property MouseIconContent. Only asset URIs are supported", 0)
					end
					icons[input] = v.Uri or ""
					host.event(input, "MouseIcon"):fire()
					host.event(input, "Changed"):fire("MouseIcon")
				end,
			},
		})
		host.keyboardShown = shown
		-- Fires the keyboard's change signals when focus showed or hid it.
		function host.keyboardMoved(input, was)
			if shown(input) ~= was then
				for _, key in { "OnScreenKeyboardVisible", "OnScreenKeyboardPosition", "OnScreenKeyboardSize" } do
					host.event(input, key):fire()
					host.event(input, "Changed"):fire(key)
				end
			end
		end
	end
	-- Input held down on each client's UserInputService: keyboard keys and mouse
	-- buttons as the InputObjects their InputBegan carried, in the order pressed, and
	-- gamepads as the last InputObject of each input. Gamepads are Xbox-style and
	-- connect when a test presses one of their buttons or calls headless.gamepad.
	local held = {}
	local function inputs(s)
		local state = held[s]
		if not state then
			state = { keys = {}, mouse = {}, pads = {} }
			held[s] = state
		end
		return state
	end
	-- An InputObject, whose IsModifierKeyDown reads the keyboard of its client.
	do
		local MODIFIERS = {
			[Enum.ModifierKey.Shift] = { Enum.KeyCode.LeftShift, Enum.KeyCode.RightShift },
			[Enum.ModifierKey.Ctrl] = { Enum.KeyCode.LeftControl, Enum.KeyCode.RightControl },
			[Enum.ModifierKey.Alt] = { Enum.KeyCode.LeftAlt, Enum.KeyCode.RightAlt },
			[Enum.ModifierKey.Meta] = { Enum.KeyCode.LeftMeta, Enum.KeyCode.RightMeta, Enum.KeyCode.LeftSuper, Enum.KeyCode.RightSuper },
		}
		local metas = {}
		function host.inputObject(input, data)
			if not input then
				input = false
			end
			if not metas[input] then
				metas[input] = {
					__index = {
						IsModifierKeyDown = function(_, modifier)
							if type(modifier) == "string" then
								modifier = Enum.ModifierKey:FromName(modifier)
							end
							local keys = MODIFIERS[modifier] or error(`Unable to cast {typeof(modifier)} to ModifierKey`, 2)
							for _, held in if input then inputs(input).keys else {} do
								if table.find(keys, held.KeyCode) then
									return true
								end
							end
							return false
						end,
					},
				}
			end
			return setmetatable(data, metas[input])
		end
	end
	local GAMEPAD_KEYS = {
		Enum.KeyCode.ButtonX,
		Enum.KeyCode.ButtonY,
		Enum.KeyCode.ButtonA,
		Enum.KeyCode.ButtonB,
		Enum.KeyCode.ButtonR1,
		Enum.KeyCode.ButtonL1,
		Enum.KeyCode.ButtonR2,
		Enum.KeyCode.ButtonL2,
		Enum.KeyCode.ButtonR3,
		Enum.KeyCode.ButtonL3,
		Enum.KeyCode.ButtonStart,
		Enum.KeyCode.ButtonSelect,
		Enum.KeyCode.DPadLeft,
		Enum.KeyCode.DPadRight,
		Enum.KeyCode.DPadUp,
		Enum.KeyCode.DPadDown,
		Enum.KeyCode.Thumbstick1,
		Enum.KeyCode.Thumbstick2,
	}
	local MOUSE_BUTTONS = {
		[Enum.UserInputType.MouseButton1] = true,
		[Enum.UserInputType.MouseButton2] = true,
		[Enum.UserInputType.MouseButton3] = true,
	}
	local function isGamepad(kind)
		return typeof(kind) == "EnumItem" and kind.EnumType == Enum.UserInputType and kind.Name:match("^Gamepad%d+$")
	end
	local function enumArg(value, enum, n)
		if value == nil then
			error(`Argument {n} missing or nil`, 3)
		elseif typeof(value) == "EnumItem" and value.EnumType == enum then
			return value
		end
		local ok, item = pcall(function()
			return enum[value]
		end)
		if type(value) == "string" and ok and item then
			return item
		end
		error(`Unable to cast {typeof(value)} to {(tostring(enum):gsub("^Enum%.", ""))}`, 3)
	end
	local function present(list, key)
		for i, data in list do
			if data.KeyCode == key or data.UserInputType == key then
				return i
			end
		end
		return nil
	end
	method("UserInputService", "IsKeyDown", function(s, key)
		return present(inputs(s).keys, enumArg(key, Enum.KeyCode, 1)) ~= nil
	end)
	method("UserInputService", "GetKeysPressed", function(s)
		return table.clone(inputs(s).keys)
	end)
	method("UserInputService", "IsMouseButtonPressed", function(s, button)
		return present(inputs(s).mouse, enumArg(button, Enum.UserInputType, 1)) ~= nil
	end)
	method("UserInputService", "GetMouseButtonsPressed", function(s)
		return table.clone(inputs(s).mouse)
	end)
	method("UserInputService", "GetConnectedGamepads", function(s)
		local list = {}
		for kind in inputs(s).pads do
			table.insert(list, kind)
		end
		table.sort(list, function(a, b)
			return a.Value < b.Value
		end)
		return list
	end)
	method("UserInputService", "GetGamepadConnected", function(s, kind)
		return inputs(s).pads[enumArg(kind, Enum.UserInputType, 1)] ~= nil
	end)
	method("UserInputService", "IsGamepadButtonDown", function(s, kind, key)
		local pad = inputs(s).pads[enumArg(kind, Enum.UserInputType, 1)]
		local data = pad and pad[enumArg(key, Enum.KeyCode, 2)]
		return data ~= nil and data.UserInputState == Enum.UserInputState.Begin
	end)
	-- Every gamepad may navigate the GUI until SetNavigationGamepad turns it off.
	local navigation = {}
	local function gamepadArg(kind, n)
		kind = enumArg(kind, Enum.UserInputType, n)
		if not isGamepad(kind) then
			error(`Argument {n} must be a gamepad UserInputType`, 3)
		end
		return kind
	end
	method("UserInputService", "SetNavigationGamepad", function(s, kind, enabled)
		kind = gamepadArg(kind, 1)
		navigation[s] = navigation[s] or {}
		navigation[s][kind] = enabled == true
	end)
	method("UserInputService", "IsNavigationGamepad", function(s, kind)
		kind = gamepadArg(kind, 1)
		return (navigation[s] or {})[kind] ~= false
	end)
	method("UserInputService", "GetNavigationGamepads", function(s)
		local list = {}
		for _, kind in s:GetConnectedGamepads() do
			if (navigation[s] or {})[kind] ~= false then
				table.insert(list, kind)
			end
		end
		return list
	end)
	method("UserInputService", "GamepadSupports", function(s, kind, key)
		kind, key = gamepadArg(kind, 1), enumArg(key, Enum.KeyCode, 2)
		return inputs(s).pads[kind] ~= nil and table.find(GAMEPAD_KEYS, key) ~= nil
	end)
	method("UserInputService", "GetSupportedGamepadKeyCodes", function(s, kind)
		kind = gamepadArg(kind, 1)
		return if inputs(s).pads[kind] then table.clone(GAMEPAD_KEYS) else {}
	end)
	-- Button images come from headless.keyCodeImages[keyCode] while a gamepad is
	-- connected; Roblox's own image paths are not documented.
	method("UserInputService", "GetImageForKeyCode", function(s, key)
		key = enumArg(key, Enum.KeyCode, 1)
		if not next(inputs(s).pads) then
			return ""
		end
		local images = headless.keyCodeImages or {}
		local image = images[key] or images[key.Name]
		if image == nil then
			host.limit("missingKeyCodeImage")
		end
		return image or ""
	end)
	-- Inputs a gamepad has not used report UserInputState.None.
	method("UserInputService", "GetGamepadState", function(s, kind)
		kind = enumArg(kind, Enum.UserInputType, 1)
		local pad = inputs(s).pads[kind]
		local list = {}
		for _, key in if pad then GAMEPAD_KEYS else {} do
			table.insert(list, pad[key] or host.inputObject(s, {
				KeyCode = key,
				UserInputType = kind,
				UserInputState = Enum.UserInputState.None,
				Position = Vector3.zero,
				Delta = Vector3.zero,
			}))
		end
		return list
	end)
	-- A US QWERTY keyboard: a key that types a character gives that character, as
	-- typed without Shift, and other keys their KeyCode name. Gamepad buttons use
	-- Xbox names once a gamepad is connected. Abbreviated covers the three
	-- abbreviations Roblox documents.
	local CHARACTERS = {
		Zero = "0",
		One = "1",
		Two = "2",
		Three = "3",
		Four = "4",
		Five = "5",
		Six = "6",
		Seven = "7",
		Eight = "8",
		Nine = "9",
		Minus = "-",
		Equals = "=",
		LeftBracket = "[",
		RightBracket = "]",
		BackSlash = "\\",
		Semicolon = ";",
		Quote = "'",
		Comma = ",",
		Period = ".",
		Slash = "/",
		Backquote = "`",
		Exclaim = "1",
		At = "2",
		Hash = "3",
		Dollar = "4",
		Percent = "5",
		Caret = "6",
		Ampersand = "7",
		Asterisk = "8",
		LeftParenthesis = "9",
		RightParenthesis = "0",
		Underscore = "-",
		Plus = "=",
		LeftCurly = "[",
		RightCurly = "]",
		Pipe = "\\",
		Colon = ";",
		QuotedDouble = "'",
		LessThan = ",",
		GreaterThan = ".",
		Question = "/",
		Tilde = "`",
	}
	local XBOX = {
		ButtonL1 = "ButtonLB",
		ButtonL2 = "ButtonLT",
		ButtonL3 = "ButtonLS",
		ButtonR1 = "ButtonRB",
		ButtonR2 = "ButtonRT",
		ButtonR3 = "ButtonRS",
	}
	local ABBREVIATED = { LeftControl = "LCtrl", Backspace = "Bksp", Escape = "Esc" }
	method("UserInputService", "GetStringForKeyCode", function(s, key, format)
		local name = enumArg(key, Enum.KeyCode, 1).Name
		format = if format == nil then Enum.KeyCodeStringFormat.Default else enumArg(format, Enum.KeyCodeStringFormat, 2)
		if #name == 1 and name:match("%u") then
			return name
		elseif CHARACTERS[name] then
			return CHARACTERS[name]
		elseif XBOX[name] and next(inputs(s).pads) then
			return XBOX[name]
		elseif format == Enum.KeyCodeStringFormat.Abbreviated and ABBREVIATED[name] then
			return ABBREVIATED[name]
		end
		return name
	end)
	-- A player's Mouse follows the synthetic mouse (headless.moveMouse) and its
	-- DataModel's CurrentCamera. X and Y are the mouse's position under the top bar,
	-- and ViewSizeX and ViewSizeY the viewport below it. UnitRay is the camera's ray
	-- through the mouse, as ScreenPointToRay gives it, and Origin a CFrame at its
	-- start facing along it. Hit and Target are where that ray meets a part within
	-- 1000 studs, as Workspace:Raycast finds it, ignoring TargetFilter and its
	-- descendants; with nothing there Hit is 1000 studs along the ray and Target nil.
	-- Hit faces along the ray without the camera's roll, and TargetSurface is the
	-- face the ray meets, Right with no target, as Roblox documents.
	local mouseEvent, mouseKey
	do
	local mouseBusy = {}
	local function mouseRay(mouse)
		local world = mouse:FindFirstAncestorOfClass("DataModel")
		local camera = world and world:GetService("Workspace").CurrentCamera
		if not camera then
			return Ray.new(Vector3.zero, -Vector3.zAxis), nil
		end
		local at = headless.mouseLocation or Vector2.zero
		return camera:ScreenPointToRay(at.X, at.Y), world
	end
	local function mouseHit(mouse)
		local ray, world = mouseRay(mouse)
		if not world then
			return ray, nil
		end
		local params = env.RaycastParams.new()
		local filter = mouse.TargetFilter
		if filter then
			params.FilterDescendantsInstances = { filter }
		end
		return ray, world:GetService("Workspace"):Raycast(ray.Origin, ray.Direction * 1000, params)
	end
	local function facing(at, direction)
		local upward = if math.abs(direction.Unit.Y) > 0.999 then Vector3.zAxis else Vector3.yAxis
		return CFrame.lookAt(at, at + direction, upward)
	end
	local SURFACES = {
		{ Vector3.xAxis, Enum.NormalId.Right },
		{ -Vector3.xAxis, Enum.NormalId.Left },
		{ Vector3.yAxis, Enum.NormalId.Top },
		{ -Vector3.yAxis, Enum.NormalId.Bottom },
		{ Vector3.zAxis, Enum.NormalId.Back },
		{ -Vector3.zAxis, Enum.NormalId.Front },
	}
	local function viewport(mouse)
		local world = mouse:FindFirstAncestorOfClass("DataModel")
		local camera = world and world:GetService("Workspace").CurrentCamera
		local size = if camera then camera.ViewportSize else Vector2.zero
		return size - Vector2.new(0, host.guiInset().Y)
	end
	host.derivedProps.derive("PlayerMouse", {
		X = {
			function()
				return (headless.mouseLocation or Vector2.zero).X // 1
			end,
		},
		Y = {
			function()
				return (headless.mouseLocation or Vector2.zero).Y // 1
			end,
		},
		ViewSizeX = {
			function(mouse)
				return viewport(mouse).X // 1
			end,
		},
		ViewSizeY = {
			function(mouse)
				return viewport(mouse).Y // 1
			end,
		},
		UnitRay = {
			function(mouse)
				return (mouseRay(mouse))
			end,
		},
		Origin = {
			function(mouse)
				local ray = mouseRay(mouse)
				return facing(ray.Origin, ray.Direction)
			end,
		},
		Hit = {
			function(mouse)
				local ray, result = mouseHit(mouse)
				return facing(if result then result.Position else ray.Origin + ray.Direction * 1000, ray.Direction)
			end,
		},
		Target = {
			function(mouse)
				local _, result = mouseHit(mouse)
				return result and result.Instance
			end,
		},
		TargetSurface = {
			function(mouse)
				local _, result = mouseHit(mouse)
				if not result then
					return Enum.NormalId.Right
				end
				local n = result.Instance.CFrame:VectorToObjectSpace(result.Normal)
				local best, surface = -math.huge, Enum.NormalId.Right
				for _, entry in SURFACES do
					local d = n:Dot(entry[1])
					if d > best then
						best, surface = d, entry[2]
					end
				end
				return surface
			end,
		},
		Icon = {
			host.derivedProps.stored("Icon", ""),
			function(_, v)
				host.derivedProps.expect("Icon", "string", v)
			end,
		},
		-- Icon as Content.
		IconContent = {
			function(mouse)
				return if mouse.Icon == "" then Content.none else Content.fromUri(mouse.Icon)
			end,
			function(mouse, v)
				host.derivedProps.expect("IconContent", "Content", v)
				if v.SourceType ~= Enum.ContentSourceType.Uri and v.SourceType ~= Enum.ContentSourceType.None then
					error("Unable to assign property IconContent. Only asset URIs are supported", 0)
				end
				mouse.Icon = v.Uri or ""
				return true
			end,
		},
	})
	-- A client's mouse fires Button1Down and the rest as its buttons, wheel and
	-- position change, after UserInputService, and Idle each frame that no other
	-- mouse event fired. The middle button has no Mouse events.
	local BUTTONS = {
		[Enum.UserInputType.MouseButton1] = "Button1",
		[Enum.UserInputType.MouseButton2] = "Button2",
	}
	function mouseEvent(player, name, down)
		if typeof(name) == "EnumItem" then
			name = BUTTONS[name] and BUTTONS[name] .. (if down then "Down" else "Up")
		end
		local world = headless.clientGame(player)
		local me = world and world:GetService("Players").LocalPlayer
		local mouse = me and me:FindFirstChildOfClass("PlayerMouse")
		if mouse and name then
			mouseBusy[mouse] = true
			mouse[name]:fire()
		end
	end
	-- KeyDown and KeyUp pass a key as one character, the low byte of its KeyCode, so
	-- LeftShift is "0". They fire before InputBegan and InputEnded. Tab, which the
	-- player list takes, fires only KeyUp, and keys typed into a TextBox fire neither.
	function mouseKey(world, key, down)
		local me = world:GetService("Players").LocalPlayer
		local mouse = me and me:FindFirstChildOfClass("PlayerMouse")
		if not mouse or typeof(key) ~= "EnumItem" or key.EnumType ~= Enum.KeyCode then
			return
		end
		local code = key.Value % 256
		local text = if code == 0 then "" else string.char(code)
		if not down then
			mouse.KeyUp:fire(text)
		elseif key ~= Enum.KeyCode.Tab then
			mouse.KeyDown:fire(text)
			mouse.keyDown:fire(text)
		end
	end
	method("Player", "GetMouse", function(p)
		local mouse = p:FindFirstChildOfClass("PlayerMouse")
		if mouse then
			return mouse
		end
		mouse = Instance.new("PlayerMouse")
		mouse.Parent = p
		local world = p:FindFirstAncestorOfClass("DataModel")
		if world and world ~= game then
			local idle
			idle = world:GetService("RunService").Heartbeat:Connect(function()
				if mouse.Parent ~= p then
					idle:Disconnect()
				elseif mouseBusy[mouse] then
					mouseBusy[mouse] = nil
				else
					mouse.Idle:fire()
				end
			end)
		end
		return mouse
	end)
	end
	-- ProximityPrompts. A player holds a prompt from headless.prompt or, on their
	-- client, InputHoldBegin: holding for HoldDuration triggers it, and releasing a
	-- triggered prompt ends the trigger. Hold and trigger events fire on the server
	-- and on the player's client. Every frame each client shows the closest prompts
	-- within MaxActivationDistance of its character, by Exclusivity, and indicators
	-- for prompts farther away but within MaxIndicatorDistance. Line of sight is not
	-- checked.
	local promptService = game:GetService("ProximityPromptService")
	local function promptPosition(prompt)
		local source = prompt.Parent
		if source == nil then
			return nil
		elseif source:IsA("Attachment") then
			return source.WorldPosition
		elseif source:IsA("BasePart") then
			return source.Position
		elseif source:IsA("Model") and source.PrimaryPart then
			return source:GetPivot().Position
		end
		return nil
	end
	local function promptDistance(prompt, player)
		local world = prompt:FindFirstAncestorOfClass("DataModel")
		local pos = world and promptPosition(prompt)
		if
			not pos
			or not prompt.Enabled
			or not world:GetService("ProximityPromptService").Enabled
			or not prompt:IsDescendantOf(world:GetService("Workspace"))
			or not player.Character
		then
			return nil
		end
		return player:DistanceFromCharacter(pos)
	end
	local function reachable(prompt, player)
		local d = player.Parent ~= nil and promptDistance(prompt, player)
		return d and d <= prompt.MaxActivationDistance
	end
	local function promptEvent(prompt, player, key, serviceKey)
		prompt[key]:fire(player)
		promptService[serviceKey]:fire(prompt, player)
		local copy, me = host.clientCopy(player, prompt), host.clientCopy(player, player)
		if copy and me then
			host.onClient(player, function()
				copy[key]:fire(me)
				copy:FindFirstAncestorOfClass("DataModel"):GetService("ProximityPromptService")[serviceKey]:fire(copy, me)
			end)
		end
	end
	local holds = {}
	local function endHold(prompt, player)
		local hold = holds[prompt] and holds[prompt][player]
		if not hold then
			return
		end
		holds[prompt][player] = nil
		if hold.timed then
			promptEvent(prompt, player, "PromptButtonHoldEnded", "PromptButtonHoldEnded")
		end
		if hold.triggered then
			promptEvent(prompt, player, "TriggerEnded", "PromptTriggerEnded")
		end
	end
	local function beginHold(prompt, player)
		holds[prompt] = holds[prompt] or {}
		if holds[prompt][player] or not reachable(prompt, player) then
			return nil
		end
		local hold = { timed = prompt.HoldDuration > 0, triggered = false }
		holds[prompt][player] = hold
		if not hold.timed then
			hold.triggered = true
			promptEvent(prompt, player, "Triggered", "PromptTriggered")
			return hold
		end
		promptEvent(prompt, player, "PromptButtonHoldBegan", "PromptButtonHoldBegan")
		env.task.delay(prompt.HoldDuration, function()
			if holds[prompt][player] ~= hold then
				return
			elseif reachable(prompt, player) then
				hold.triggered = true
				promptEvent(prompt, player, "Triggered", "PromptTriggered")
			else
				endHold(prompt, player)
			end
		end)
		return hold
	end
	-- Dialogs. headless.dialog(player, dialog) starts a conversation as clicking the
	-- speech bubble does, when the player's character is within ConversationDistance
	-- of the dialog's parent part and, for SinglePlayer, no one else is in it; it
	-- returns whether it started. headless.dialog(player, dialog, choice) says one of
	-- the DialogChoices offered: the dialog's own at first, then those under the last
	-- choice. That fires DialogChoiceSelected on the player's client, and a choice
	-- with nothing under it and GoodbyeChoiceActive false ends the conversation, as
	-- does headless.dialog(player, dialog, false), saying goodbye, and walking out of
	-- range. InUse is true while anyone is in the conversation. Nothing is drawn.
	do
		local talks = {}
		local watching
		local function partOf(dialog)
			local part = dialog.Parent
			return if part and part:IsA("BasePart") then part else nil
		end
		local function inRange(dialog, player)
			local part, character = partOf(dialog), player.Character
			return part ~= nil and character ~= nil and (character:GetPivot().Position - part.Position).Magnitude <= dialog.ConversationDistance
		end
		local function leave(dialog, player)
			local t = talks[dialog]
			if not (t and t[player]) then
				return
			end
			t[player] = nil
			if next(t) == nil then
				talks[dialog] = nil
				if dialog.InUse then
					dialog.InUse = false
				end
			end
		end
		local function watch()
			watching = watching
				or heartbeat:Connect(function()
					for dialog, t in talks do
						for player in t do
							if player.Parent == nil or host.isDestroyed(dialog) or not inRange(dialog, player) then
								leave(dialog, player)
							end
						end
					end
					if next(talks) == nil then
						watching:Disconnect()
						watching = nil
					end
				end)
		end
		local function offered(node)
			local list = {}
			for _, child in node:GetChildren() do
				if child:IsA("DialogChoice") then
					table.insert(list, child)
				end
			end
			return list
		end
		method("Dialog", "GetCurrentPlayers", function(dialog)
			-- A client's copy lists the client's copies of the players.
			local source = host.original and host.original(dialog) or dialog
			local world = dialog:FindFirstAncestorOfClass("DataModel")
			local me = source ~= dialog and world and host.original(world:GetService("Players").LocalPlayer)
			local list = {}
			for player in talks[source] or {} do
				local entry = if me then host.clientCopy(me, player) else player
				if entry then
					table.insert(list, entry)
				end
			end
			return list
		end)
		host.property("Dialog", "DialogChoiceSelected", function(o)
			return host.event(o, "DialogChoiceSelected")
		end)
		host.derive("Dialog", {
			InUse = {
				function(dialog)
					local ok, v = pcall(host.rawGet, dialog, "InUse")
					return ok and v == true
				end,
				function(_, v)
					host.derivedProps.expect("InUse", "boolean", v)
				end,
			},
			TriggerDistance = {
				function(dialog)
					return host.rawGet(dialog, "TriggerDistance")
				end,
				function(dialog, v)
					host.derivedProps.expect("TriggerDistance", "number", v)
					local n = math.clamp(v, 0, 400)
					if n ~= v and v == v then
						dialog.TriggerDistance = n
						return true
					end
					return nil
				end,
			},
		})
		function headless.dialog(player, dialog, choice)
			assert(typeof(player) == "Instance" and player:IsA("Player"), "Expected a Player")
			assert(typeof(dialog) == "Instance" and dialog:IsA("Dialog"), "Expected a Dialog")
			local t = talks[dialog]
			if choice == nil then
				if t and t[player] then
					return true
				elseif not inRange(dialog, player) then
					return false
				elseif t and dialog.BehaviorType == Enum.DialogBehaviorType.SinglePlayer then
					return false
				end
				talks[dialog] = t or {}
				talks[dialog][player] = { node = dialog }
				if not dialog.InUse then
					dialog.InUse = true
				end
				watch()
				return true
			end
			local talk = t and t[player]
			assert(talk, "The player is not in this dialog")
			if choice == false then
				leave(dialog, player)
				return true
			end
			assert(typeof(choice) == "Instance" and table.find(offered(talk.node), choice), "That DialogChoice is not offered")
			talk.node = choice
			local copy = host.clientCopy(player, dialog)
			local said = host.clientCopy(player, choice)
			if copy and said then
				local me = host.clientCopy(player, player)
				host.onClient(player, function()
					copy.DialogChoiceSelected:fire(me, said)
				end)
			end
			if #offered(choice) == 0 and not choice.GoodbyeChoiceActive then
				leave(dialog, player)
			end
			return true
		end
	end
	-- Presses a prompt for a player and releases it once triggered, or with
	-- `down`, only presses (true) or releases (false) it.
	function headless.prompt(player, prompt, down)
		assert(player.Parent == game.Players and prompt:IsA("ProximityPrompt"), "Invalid interaction")
		host.active(player)
		if down == false then
			endHold(prompt, player)
			return
		end
		assert(
			prompt.Enabled
				and promptService.Enabled
				and prompt:IsDescendantOf(env.workspace)
				and promptPosition(prompt),
			"Invalid interaction"
		)
		assert(reachable(prompt, player), "Out of range")
		local hold = beginHold(prompt, player)
		if down == nil and hold then
			while holds[prompt][player] == hold and not hold.triggered do
				env.task.wait()
			end
			endHold(prompt, player)
		end
	end
	for key, down in { InputHoldBegin = true, InputHoldEnd = false } do
		method("ProximityPrompt", key, function(copy)
			local world = copy:FindFirstAncestorOfClass("DataModel")
			local me = world and world:GetService("Players").LocalPlayer
			local prompt, player = host.original(copy), me and host.original(me)
			if prompt and player then
				host.onServer(function()
					if down then
						beginHold(prompt, player)
					else
						endHold(prompt, player)
					end
				end)
			end
		end)
	end
	local function promptKind(input)
		local last = input:GetLastInputType()
		if last.Name:match("^Gamepad") or (input.GamepadEnabled and not input.KeyboardEnabled) then
			return Enum.ProximityPromptInputType.Gamepad
		elseif input.TouchEnabled and not input.KeyboardEnabled then
			return Enum.ProximityPromptInputType.Touch
		end
		return Enum.ProximityPromptInputType.Keyboard
	end
	local function showPrompts(player, view)
		local world = view.workspace.Parent
		local me = host.clientCopy(player, player)
		local service = world:GetService("ProximityPromptService")
		local kind = promptKind(world:GetService("UserInputService"))
		local near = {}
		for prompt in view.prompts do
			if not prompt:IsDescendantOf(view.workspace) then
				view.prompts[prompt] = nil
				continue
			end
			local d = me and promptDistance(prompt, me)
			if d then
				table.insert(near, { prompt = prompt, distance = d })
			end
		end
		table.sort(near, function(a, b)
			return a.distance < b.distance
		end)
		local states, keys, global, shown, indicators = {}, {}, false, 0, 0
		for _, entry in near do
			local prompt, d = entry.prompt, entry.distance
			if d <= prompt.MaxActivationDistance then
				local key = if kind == Enum.ProximityPromptInputType.Gamepad
					then prompt.GamepadKeyCode
					else prompt.KeyboardKeyCode
				local mode = prompt.Exclusivity
				local show = shown < service.MaxPromptsVisible
					and (
						mode == Enum.ProximityPromptExclusivity.AlwaysShow
						or not global
							and (if mode == Enum.ProximityPromptExclusivity.OneGlobally
								then next(keys) == nil
								else not keys[key])
					)
				if show then
					shown += 1
					states[prompt] = kind
					if mode == Enum.ProximityPromptExclusivity.OneGlobally then
						global = true
					elseif mode == Enum.ProximityPromptExclusivity.OnePerButton then
						keys[key] = true
					end
				end
			elseif
				prompt.MaxIndicatorDistance > 0
				and d <= prompt.MaxIndicatorDistance
				and indicators < math.clamp(service.MaxIndicatorsVisible, 0, 64)
			then
				indicators += 1
				states[prompt] = "indicator"
			end
		end
		local old, order = view.states, {}
		for _, entry in near do
			if states[entry.prompt] then
				table.insert(order, entry.prompt)
			end
		end
		local hide, show = {}, {}
		for _, prompt in view.order do
			if states[prompt] ~= old[prompt] then
				table.insert(hide, { prompt, old[prompt] })
			end
		end
		for _, prompt in order do
			if old[prompt] ~= states[prompt] then
				table.insert(show, { prompt, states[prompt] })
			end
		end
		view.states, view.order = states, order
		if not hide[1] and not show[1] then
			return
		end
		host.onClient(player, function()
			for _, item in hide do
				local prompt, state = item[1], item[2]
				if state == "indicator" then
					prompt.IndicatorHidden:fire()
					service.IndicatorHidden:fire(prompt)
				else
					prompt.PromptHidden:fire()
					service.PromptHidden:fire(prompt)
					local original = host.original(prompt)
					if original then
						host.onServer(function()
							endHold(original, player)
						end)
					end
				end
			end
			for _, item in show do
				local prompt, state = item[1], item[2]
				if state == "indicator" then
					prompt.IndicatorShown:fire()
					service.IndicatorShown:fire(prompt)
				else
					prompt.PromptShown:fire(state)
					service.PromptShown:fire(prompt, state)
				end
			end
		end)
	end
	-- The prompts are checked once a client exists, so that a test without clients
	-- keeps jumping the virtual clock between waits.
	local views, watching = {}, false
	function host.clientStarted()
		if watching then
			return
		end
		watching = true
		host.watchOrientation()
		heartbeat:Connect(function()
			for player, view in views do
				if player.Parent == nil or host.clientCopy(player, env.workspace) ~= view.workspace then
					views[player] = nil
				end
			end
			for _, player in game:GetService("Players"):GetPlayers() do
				local ws = host.clientCopy(player, env.workspace)
				local view = views[player]
				if ws and not view then
					view = { workspace = ws, prompts = {}, states = {}, order = {} }
					views[player] = view
					for _, obj in ws:GetDescendants() do
						if obj:IsA("ProximityPrompt") then
							view.prompts[obj] = true
						end
					end
					ws.DescendantAdded:Connect(function(obj)
						if obj:IsA("ProximityPrompt") then
							view.prompts[obj] = true
						end
					end)
				end
				if view then
					showPrompts(player, view)
				end
			end
		end)
	end
	for class, names in {
		ProximityPrompt = { "PromptShown", "PromptHidden", "IndicatorShown", "IndicatorHidden" },
		ProximityPromptService = {
			"PromptShown",
			"PromptHidden",
			"IndicatorShown",
			"IndicatorHidden",
			"PromptTriggerEnded",
		},
	} do
		for _, key in names do
			property(class, key, function(o)
				return host.event(o, key)
			end)
		end
	end
	local function bounds(model)
		local rotation = host.modelTurn(model)
		local lo, hi
		for _, part in model:GetDescendants() do
			if part:IsA("BasePart") then
				local box, size = host.boxOf(part)
				local cf = rotation:ToObjectSpace(box)
				local r = (cf.RightVector:Abs() * size.X + cf.UpVector:Abs() * size.Y + cf.LookVector:Abs() * size.Z)
					/ 2
				local a, b = cf.Position - r, cf.Position + r
				lo = if lo then lo:Min(a) else a
				hi = if hi then hi:Max(b) else b
			end
		end
		if not lo then
			return model:GetPivot(), Vector3.zero
		end
		return rotation * CFrame.new((lo + hi) / 2), hi - lo
	end
	method("Model", "GetBoundingBox", bounds)
	method("Model", "GetExtentsSize", function(m)
		local _, size = bounds(m)
		return size
	end)
	method("Model", "SetPrimaryPartCFrame", function(m, cf)
		if not m.PrimaryPart then
			error(
				"Model:SetPrimaryPartCFrame() failed because no PrimaryPart has been set, or the PrimaryPart no longer exists. Please set Model.PrimaryPart before using this.",
				0
			)
		end
		local move = cf * m:GetPivot():Inverse()
		host.moveRoots(host.modelParts(m), function(p)
			return move * p.CFrame
		end)
	end)
	method("Model", "GetPrimaryPartCFrame", function(m)
		return m.PrimaryPart.CFrame
	end)
	method("GuiService", "IsTenFootInterface", function()
		return false
	end)
	method("UserInputService", "GetMouseDelta", function()
		return headless.mouseDelta or Vector2.zero
	end)
	local actions = {}
	local order = 0
	-- A touch button needs a TouchEnabled client with a PlayerGui. As in Roblox, the
	-- first one adds ContextActionGui with a ContextButtonFrame, and at most 7 exist.
	-- Each button is an ImageButton named after its action, with an ActionIcon
	-- ImageLabel and an ActionTitle TextLabel. Nothing taps it.
	local function touchButton(s, name)
		local world = s.Parent
		local player = world and world:IsA("DataModel") and world:GetService("Players").LocalPlayer
		local gui = player and player:FindFirstChildOfClass("PlayerGui")
		if not gui or not world:GetService("UserInputService").TouchEnabled then
			return nil
		end
		local count = 0
		for _, action in actions[s] do
			if action.button and action.button.Parent then
				count += 1
			end
		end
		if count >= 7 then
			return nil
		end
		local screen = gui:FindFirstChild("ContextActionGui")
		if not screen then
			screen = Instance.new("ScreenGui")
			screen.Name = "ContextActionGui"
			screen.ResetOnSpawn = false
			screen.Parent = gui
		end
		local frame = screen:FindFirstChild("ContextButtonFrame")
		if not frame then
			frame = Instance.new("Frame")
			frame.Name = "ContextButtonFrame"
			frame.BackgroundTransparency = 1
			frame.Size = UDim2.fromScale(1, 1)
			frame.Parent = screen
		end
		local button = Instance.new("ImageButton")
		button.Name = name
		button.BackgroundTransparency = 1
		button.Size = UDim2.fromOffset(70, 70)
		local icon = Instance.new("ImageLabel")
		icon.Name = "ActionIcon"
		icon.BackgroundTransparency = 1
		icon.Size = UDim2.fromScale(1, 1)
		icon.Parent = button
		local title = Instance.new("TextLabel")
		title.Name = "ActionTitle"
		title.BackgroundTransparency = 1
		title.Size = UDim2.fromScale(1, 1)
		title.Text = ""
		title.Parent = button
		button.Parent = frame
		return button
	end
	local function drop(action)
		if action and action.button then
			action.button:Destroy()
		end
	end
	local function bind(s, name, fn, touch, priority, ...)
		if name == nil then
			error("Argument 1 missing or nil", 3)
		elseif fn == nil then
			error("Argument 2 missing or nil", 3)
		end
		name = tostring(name)
		actions[s] = actions[s] or {}
		drop(actions[s][name])
		order += 1
		local action = { name = name, fn = fn, keys = { ... }, priority = priority, order = order, touch = touch == true }
		actions[s][name] = action
		if action.touch then
			action.button = touchButton(s, name)
		end
	end
	method("ContextActionService", "BindActionAtPriority", function(s, name, fn, touch, priority, ...)
		if priority == nil then
			error("Argument 4 missing or nil", 2)
		elseif tonumber(priority) == nil then
			error(`Unable to cast {typeof(priority)} to int`, 2)
		end
		bind(s, name, fn, touch, tonumber(priority) // 1, ...)
	end)
	method("ContextActionService", "BindAction", function(s, name, fn, touch, ...)
		bind(s, name, fn, touch, 2000, ...)
	end)
	method("ContextActionService", "UnbindAction", function(s, name)
		if name == nil then
			error("Argument 1 missing or nil", 2)
		end
		name = tostring(name)
		if actions[s] then
			drop(actions[s][name])
			actions[s][name] = nil
		end
	end)
	method("ContextActionService", "UnbindAllActions", function(s)
		for _, action in actions[s] or {} do
			drop(action)
		end
		actions[s] = nil
	end)
	-- stackOrder is the action's place in the stack, lowest priority and oldest first.
	local function info(s, action)
		local below = 1
		for _, other in actions[s] do
			if
				other.priority < action.priority
				or (other.priority == action.priority and other.order < action.order)
			then
				below += 1
			end
		end
		return {
			stackOrder = below,
			priorityLevel = action.priority,
			createTouchButton = action.touch or nil,
			inputTypes = table.clone(action.keys),
			title = action.title,
			description = action.description,
			image = action.image,
		}
	end
	method("ContextActionService", "GetBoundActionInfo", function(s, name)
		if name == nil then
			error("Argument 1 missing or nil", 2)
		end
		local action = actions[s] and actions[s][tostring(name)]
		return if action then info(s, action) else {}
	end)
	method("ContextActionService", "GetAllBoundActionInfo", function(s)
		local all = {}
		for name, action in actions[s] or {} do
			all[name] = info(s, action)
		end
		return all
	end)
	method("ContextActionService", "GetButton", function(s, name)
		env.task.wait()
		local action = actions[s] and actions[s][tostring(name)]
		local button = action and action.button
		return if button and button.Parent then button else nil
	end)
	-- Title, description and image are kept for GetBoundActionInfo even without a button.
	for key, set in {
		SetTitle = function(action, value)
			action.title = tostring(value)
			if action.button then
				action.button.ActionTitle.Text = action.title
			end
		end,
		SetDescription = function(action, value)
			action.description = tostring(value)
		end,
		SetImage = function(action, value)
			action.image = tostring(value)
			if action.button then
				action.button.ActionIcon.Image = action.image
			end
		end,
		SetPosition = function(action, value)
			if action.button then
				action.button.Position = value
			end
		end,
	} do
		method("ContextActionService", key, function(s, name, value)
			if name == nil or value == nil then
				error(`Argument {if name == nil then 1 else 2} missing or nil`, 2)
			end
			local action = actions[s] and actions[s][tostring(name)]
			if action then
				set(action, value)
			end
		end)
	end
	-- Keys bound with BindActivate activate the equipped tool, when no action sinks
	-- them. Only Keyboard bindings can fire, through headless.key.
	local activators = {}
	local function inputType(value)
		if value == nil then
			error("Argument 1 missing or nil", 3)
		end
		if typeof(value) == "EnumItem" and value.EnumType == Enum.UserInputType then
			return value
		end
		local ok, item = pcall(function()
			return Enum.UserInputType[value]
		end)
		if type(value) == "string" and ok and item then
			return item
		end
		error(`Unable to cast {typeof(value)} to UserInputType`, 3)
	end
	method("ContextActionService", "BindActivate", function(s, kind, ...)
		kind = inputType(kind)
		activators[s] = activators[s] or {}
		activators[s][kind] = activators[s][kind] or {}
		for _, key in { ... } do
			if typeof(key) == "EnumItem" and key.EnumType == Enum.KeyCode then
				activators[s][kind][key] = true
			end
		end
	end)
	method("ContextActionService", "UnbindActivate", function(s, kind, key)
		kind = inputType(kind)
		local keys = activators[s] and activators[s][kind]
		if not keys then
			return
		elseif key == nil then
			activators[s][kind] = nil
		else
			keys[key] = nil
		end
	end)
	local function activate(cas, data, down)
		local keys = activators[cas] and activators[cas][data.UserInputType]
		local player = cas.Parent:GetService("Players").LocalPlayer
		local character = player and player.Character
		local tool = character and character:FindFirstChildOfClass("Tool")
		if keys and keys[data.KeyCode] and tool and not tool.ManualActivationOnly then
			if down then
				tool:Activate()
			else
				tool:Deactivate()
			end
		end
	end
	-- Connects or disconnects a gamepad on the player's client.
	function headless.gamepad(player, kind, connected)
		assert(isGamepad(kind), "Expected a gamepad UserInputType such as Enum.UserInputType.Gamepad1")
		local world = headless.clientGame(player)
		local input = world:GetService("UserInputService")
		local pads = inputs(input).pads
		if (pads[kind] ~= nil) == (connected ~= false) then
			return
		end
		pads[kind] = if connected ~= false then {} else nil
		overrides[input] = overrides[input] or {}
		overrides[input].GamepadEnabled = next(pads) ~= nil
		host.onClient(player, function()
			local e = if connected ~= false then input.GamepadConnected else input.GamepadDisconnected
			e:fire(kind)
			if not overrides[input].GamepadEnabled then
				world:GetService("GamepadService"):DisableGamepadCursor()
			end
		end)
	end
	-- GUI hit tests use the estimated layout. The objects at a point come from a
	-- container's enabled ScreenGuis, top to bottom: higher DisplayOrder first, then
	-- by ZIndex as the ScreenGui's ZIndexBehavior orders them, later siblings on top.
	-- Invisible objects and parts clipped by a ClipsDescendants ancestor are skipped.
	local function before(a, b)
		for i = 1, math.min(#a, #b) do
			if a[i] ~= b[i] then
				return a[i] < b[i]
			end
		end
		return #a < #b
	end
	-- With alone, the container is the one layer looked in.
	local function guiObjectsAt(container, x, y, alone)
		host.limit("approximateLayout")
		local guis = {}
		for i, gui in if alone then { container } else container:GetChildren() do
			if gui:IsA(if alone then "LayerCollector" else "ScreenGui") and gui.Enabled then
				table.insert(guis, { gui = gui, key = { gui.DisplayOrder, i } })
			end
		end
		table.sort(guis, function(a, b)
			return before(b.key, a.key)
		end)
		local found = {}
		for _, entry in guis do
			local gui = entry.gui
			local sibling = gui.ZIndexBehavior == Enum.ZIndexBehavior.Sibling
			local hits, order = {}, 0
			local function walk(parent, path, clipped)
				for i, child in parent:GetChildren() do
					if not child:IsA("GuiObject") or not child.Visible then
						continue
					end
					order += 1
					local at, size = layout(child, false), layout(child, true)
					local inside = x >= at.X and y >= at.Y and x < at.X + size.X and y < at.Y + size.Y
					local key = table.clone(path)
					table.insert(key, child.ZIndex)
					table.insert(key, i)
					if inside and not clipped then
						table.insert(hits, { obj = child, key = if sibling then key else { child.ZIndex, order } })
					end
					walk(child, key, clipped or (child.ClipsDescendants and not inside))
				end
			end
			walk(gui, {}, false)
			table.sort(hits, function(a, b)
				return before(b.key, a.key)
			end)
			for _, hit in hits do
				table.insert(found, hit.obj)
			end
		end
		return found
	end
	method("LayerCollector", "GetGuiObjectsAtPosition", function(gui, x, y)
		return if gui.Parent then guiObjectsAt(gui, x // 1, y // 1, true) else {}
	end)
	method("BasePlayerGui", "GetGuiObjectsAtPosition", function(container, x, y)
		if type(x) ~= "number" or type(y) ~= "number" then
			error(`Unable to cast {typeof(if type(x) ~= "number" then x else y)} to int`, 2)
		end
		return guiObjectsAt(container, x // 1, y // 1)
	end)
	-- Mouse input reaches the GUI under the mouse on the player's client. The topmost
	-- interactable GuiButton receives the buttons, unless an object above it sinks them:
	-- an Active object sinks all input, and one whose InputSink is Activate (a button's
	-- default) or All sinks presses, which then reach UserInputService as processed.
	-- Movement, the wheel and trackpad gestures pass Activate objects. Every object
	-- under the mouse gets movement and wheel events.
	local BUTTON_EVENTS = {
		[Enum.UserInputType.MouseButton1] = { "MouseButton1Down", "MouseButton1Up", "MouseButton1Click", "Activated" },
		[Enum.UserInputType.MouseButton2] = {
			"MouseButton2Down",
			"MouseButton2Up",
			"MouseButton2Click",
			"SecondaryActivated",
		},
	}
	BUTTON_EVENTS[Enum.UserInputType.Touch] = BUTTON_EVENTS[Enum.UserInputType.MouseButton1]
	local pressed, hovered, clicks = {}, {}, {}
	local function interactable(obj)
		local ok, on = pcall(function()
			return obj.Interactable
		end)
		return not ok or on ~= false
	end
	local function guiUnderMouse(input, at, moving)
		local player = input.Parent:GetService("Players").LocalPlayer
		local gui = player and player:FindFirstChildOfClass("PlayerGui")
		at = at or headless.mouseLocation or Vector2.zero
		local list = if gui then guiObjectsAt(gui, at.X // 1, at.Y // 1) else {}
		local target, sunk = nil, false
		for _, obj in list do
			if target == nil and obj:IsA("GuiButton") and interactable(obj) then
				target = obj
			end
			local sink = obj.InputSink
			if obj.Active or sink == Enum.InputSink.All or (sink == Enum.InputSink.Activate and not moving) then
				sunk = true
				break
			end
		end
		return list, target, sunk, at.X // 1, at.Y // 1
	end
	host.guiUnderMouse = guiUnderMouse
	local function guiClick(input, data, down, at)
		local names = BUTTON_EVENTS[data.UserInputType]
		local _, target, sunk, x, y = guiUnderMouse(input, at)
		if not names then
			return sunk
		end
		pressed[input] = pressed[input] or {}
		local was = pressed[input][data.UserInputType]
		local primary = names[4] == "Activated"
		if down then
			-- A press on a button inside a Draggable object only drags that object.
			local drags = primary and host.guiDrag.target(input, at)
			if drags and target and target:IsDescendantOf(drags) then
				target = nil
			end
			pressed[input][data.UserInputType] = target
			if target then
				target[names[1]]:fire(x, y)
			end
			if drags then
				host.guiDrag.press(input, drags, x, y)
			end
			return sunk
		end
		pressed[input][data.UserInputType] = nil
		if primary and host.guiDrag.release(input, x, y) then
			was = nil
		end
		if target then
			target[names[2]]:fire(x, y)
		end
		if target and was == target then
			target[names[3]]:fire()
			if names[4] == "Activated" then
				local last = clicks[target]
				local count = if last and env.time() - last.at <= 0.5 then last.count + 1 else 0
				clicks[target] = { at = env.time(), count = count }
				target.Activated:fire(data, count)
			else
				target.SecondaryActivated:fire(data)
			end
		end
		return sunk
	end
	-- GuiState is NonInteractable while Interactable is false, Press while a mouse
	-- button or finger that went down on the object is held (the GuiButton that takes
	-- it), Hover while the mouse is over it, and Idle otherwise, with change signals.
	-- InputSink starts as Activate on GuiButtons and TextBoxes and None elsewhere. AbsoluteRotation
	-- adds up Rotation through the object's GuiObject ancestors.
	do
		local derive, expect = host.derivedProps.derive, host.derivedProps.expect
		local S = Enum.GuiState
		local function stateOf(obj)
			if not interactable(obj) then
				return S.NonInteractable
			end
			local world = obj:FindFirstAncestorOfClass("DataModel")
			local input = world and world ~= game and world:GetService("UserInputService")
			if input then
				for _, held in pressed[input] or {} do
					if held == obj then
						return S.Press
					end
				end
				if (hovered[input] or {})[obj] then
					return S.Hover
				end
			end
			return S.Idle
		end
		-- A destroyed object keeps no state, so hover and press lists may still hold one.
		local function announce(before)
			for obj, was in before do
				if not host.isDestroyed(obj) and stateOf(obj) ~= was then
					host.event(obj, "GuiState"):fire()
					host.event(obj, "Changed"):fire("GuiState")
					host.noteChange(obj, "GuiState")
				end
			end
		end
		local function snapshot(list)
			local before = {}
			for _, obj in list do
				if not host.isDestroyed(obj) then
					before[obj] = before[obj] or stateOf(obj)
				end
			end
			return before
		end
		host.guiStates, host.announceGuiStates = snapshot, announce
		local inner = guiClick
		guiClick = function(input, data, down, at)
			local _, target = guiUnderMouse(input, at)
			local list = { target }
			for _, obj in pressed[input] or {} do
				table.insert(list, obj)
			end
			local before = snapshot(list)
			local sunk = inner(input, data, down, at)
			announce(before)
			return sunk
		end
		local changing = {}
		derive("GuiObject", {
			GuiState = { stateOf },
			InputSink = {
				function(obj)
					local ok, v = pcall(host.rawGet, obj, "InputSink")
					return if ok then v elseif obj:IsA("GuiButton") or obj:IsA("TextBox") then Enum.InputSink.Activate else Enum.InputSink.None
				end,
				function(obj, v)
					if typeof(v) ~= "EnumItem" or v.EnumType ~= Enum.InputSink then
						local item = if type(v) == "string" then Enum.InputSink:FromName(v)
							elseif type(v) == "number" then Enum.InputSink:FromValue(v)
							else nil
						if not item then
							error(`Unable to assign property InputSink. Invalid value {tostring(v)} for enum InputSink`, 0)
						end
						obj.InputSink = item
						return true
					end
					return nil
				end,
			},
			Interactable = {
				host.derivedProps.stored("Interactable", true),
				function(obj, v)
					expect("Interactable", "boolean", v)
					changing[obj] = stateOf(obj)
				end,
			},
		})
		local afterInteractable = host.afterWrite.Interactable
		host.afterWrite.Interactable = function(o, v, ...)
			if afterInteractable then
				afterInteractable(o, v, ...)
			end
			local was = changing[o]
			changing[o] = nil
			if was ~= nil then
				announce({ [o] = was })
			end
		end
		derive("GuiBase2d", {
			AbsoluteRotation = {
				function(obj)
					local total, at = 0, obj
					while at and at:IsA("GuiObject") do
						total += at.Rotation
						at = at.Parent
					end
					return total
				end,
			},
		})
	end
	-- Moves the mouse to a position on the player's client, firing MouseLeave,
	-- MouseEnter and MouseMoved on GUI objects and InputChanged on UserInputService.
	-- A locked cursor stays where it is and reports the movement as its delta, which
	-- GetMouseDelta returns for that frame; a free cursor's delta is zero, as
	-- GetMouseDelta documents.
	function headless.moveMouse(player, position)
		assert(typeof(position) == "Vector2", "Expected a Vector2 position")
		local world = headless.clientGame(player)
		local input = world:GetService("UserInputService")
		local from = headless.mouseLocation or Vector2.zero
		host.active(player)
		host.onClient(player, function()
			host.interacted(input, false)
		end)
		if input.MouseBehavior ~= Enum.MouseBehavior.Default then
			local delta = position - from
			headless.mouseDelta = delta
			env.task.delay(0, function()
				if headless.mouseDelta == delta then
					headless.mouseDelta = Vector2.zero
				end
			end)
			host.onClient(player, function()
				input.InputChanged:fire(host.inputObject(input, {
					KeyCode = Enum.KeyCode:FromValue(0),
					UserInputType = Enum.UserInputType.MouseMovement,
					UserInputState = Enum.UserInputState.Change,
					Position = Vector3.new(from.X, from.Y, 0),
					Delta = Vector3.new(delta.X, delta.Y, 0),
				}), false)
				mouseEvent(player, "Move")
			end)
			return
		end
		headless.mouseLocation = position
		host.onClient(player, function()
			host.guiDrag.move(input, position.X // 1, position.Y // 1)
			local list, _, sunk, x, y = guiUnderMouse(input, nil, true)
			local now, old = {}, hovered[input] or {}
			local touched = table.clone(list)
			for obj in old do
				table.insert(touched, obj)
			end
			local before = host.guiStates(touched)
			for _, obj in list do
				now[obj] = true
			end
			for obj in old do
				if not now[obj] and not host.isDestroyed(obj) then
					obj.MouseLeave:fire(x, y)
				end
			end
			for _, obj in list do
				if not old[obj] then
					obj.MouseEnter:fire(x, y)
				end
				obj.MouseMoved:fire(x, y)
			end
			hovered[input] = now
			host.announceGuiStates(before)
			input.InputChanged:fire(host.inputObject(input, {
				KeyCode = Enum.KeyCode:FromValue(0),
				UserInputType = Enum.UserInputType.MouseMovement,
				UserInputState = Enum.UserInputState.Change,
				Position = Vector3.new(position.X, position.Y, 0),
				Delta = Vector3.zero,
			}), sunk)
			mouseEvent(player, "Move")
		end)
	end
	-- The wheel scrolls the ScrollingFrames under the mouse, as measured in Studio:
	-- each notch moves the canvas 100 pixels, forward toward its start, and the
	-- canvas eases there on a critically damped spring of 28.5 radians a second,
	-- snapping to the target within a pixel. Notches during the motion add to its
	-- target. The innermost frame that can still scroll vertically takes the notch;
	-- when none can, the innermost that scrolls only horizontally does. A frame
	-- scrolls vertically when ScrollingDirection allows Y and its canvas is taller
	-- than its window. A script's write to CanvasPosition stops the motion.
	;(function()
		local OMEGA, STEP = 28.5, 100
		local moving, conn = {}, nil
		local function frame(dt)
			local decay = math.exp(-OMEGA * dt)
			for sf, m in moving do
				if host.isDestroyed(sf) or sf.CanvasPosition ~= m.last then
					moving[sf] = nil
				else
					local e = m.last - m.target
					local f = (m.velocity + e * OMEGA) * dt
					e = (e + f) * decay
					m.velocity = (m.velocity - f * OMEGA) * decay
					local at = if math.abs(e.X) < 1 and math.abs(e.Y) < 1 then m.target else m.target + e
					m.last = at
					sf.CanvasPosition = at
					if at == m.target then
						moving[sf] = nil
					end
				end
			end
			if not next(moving) and conn then
				conn:Disconnect()
				conn = nil
			end
		end
		function host.wheelScroll(list, delta)
			local frames, depth = {}, {}
			for _, obj in list do
				local node = obj
				while node and node:IsA("GuiObject") do
					if node:IsA("ScrollingFrame") and not depth[node] then
						local n, up = 0, node.Parent
						while up do
							n, up = n + 1, up.Parent
						end
						depth[node] = n
						table.insert(frames, node)
					end
					node = node.Parent
				end
			end
			table.sort(frames, function(a, b)
				return depth[a] > depth[b]
			end)
			local step = -STEP * delta
			local function try(sf, axis)
				local max = (sf.AbsoluteCanvasSize - sf.AbsoluteWindowSize):Max(Vector2.zero)
				local m = moving[sf]
				local from = if m then m.target else sf.CanvasPosition
				local to = math.clamp(from[axis] + step, 0, max[axis])
				if to == from[axis] then
					return false
				end
				local target = if axis == "Y" then Vector2.new(from.X, to) else Vector2.new(to, from.Y)
				moving[sf] = { target = target, last = sf.CanvasPosition, velocity = if m then m.velocity else Vector2.zero }
				conn = conn or heartbeat:Connect(frame)
				return true
			end
			local function can(sf, axis)
				local dir = sf.ScrollingDirection
				local max = sf.AbsoluteCanvasSize - sf.AbsoluteWindowSize
				return sf.ScrollingEnabled
					and dir ~= (if axis == "Y" then Enum.ScrollingDirection.X else Enum.ScrollingDirection.Y)
					and max[axis] > 0
			end
			for _, sf in frames do
				if can(sf, "Y") and try(sf, "Y") then
					return
				end
			end
			for _, sf in frames do
				if not can(sf, "Y") and can(sf, "X") and try(sf, "X") then
					return
				end
			end
		end
	end)()
	-- Turns the mouse wheel on the player's client: a positive delta scrolls forward.
	function headless.wheel(player, delta)
		assert(type(delta) == "number" and delta ~= 0, "Expected a nonzero wheel delta")
		local world = headless.clientGame(player)
		host.active(player)
		local input = world:GetService("UserInputService")
		host.onClient(player, function()
			host.interacted(input, false)
			local list, _, sunk, x, y = guiUnderMouse(input, nil, true)
			for _, obj in list do
				local e = if delta > 0 then obj.MouseWheelForward else obj.MouseWheelBackward
				e:fire(x, y)
			end
			host.wheelScroll(list, delta)
			local at = headless.mouseLocation or Vector2.zero
			input.InputChanged:fire(host.inputObject(input, {
				KeyCode = Enum.KeyCode:FromValue(0),
				UserInputType = Enum.UserInputType.MouseWheel,
				UserInputState = Enum.UserInputState.Change,
				Position = Vector3.new(at.X, at.Y, delta),
				Delta = Vector3.zero,
			}), sunk)
			input.PointerAction:fire(delta, Vector2.zero, 0, sunk)
			mouseEvent(player, if delta > 0 then "WheelForward" else "WheelBackward")
		end)
	end
	-- A trackpad gesture on the player's client: a pan in pixels and a pinch delta,
	-- reported by PointerAction. Touch gestures go through headless.gesture instead.
	function headless.trackpad(player, pan, pinch)
		pan, pinch = pan or Vector2.zero, pinch or 0
		assert(typeof(pan) == "Vector2" and type(pinch) == "number", "Expected a Vector2 pan and a number pinch")
		local input = headless.clientGame(player):GetService("UserInputService")
		host.active(player)
		host.onClient(player, function()
			local _, _, sunk = guiUnderMouse(input, nil, true)
			input.PointerAction:fire(0, pan, pinch, sunk)
		end)
	end
	-- Device sensors on a client. headless.motion(player, {acceleration, gravity,
	-- rotation}) sets the readings it names and fires their Changed events.
	-- Acceleration needs AccelerometerEnabled and rotation GyroscopeEnabled; Roblox
	-- names both sensors for gravity, so either will do. A rotation reading's
	-- Position is the CFrame's XYZ Euler angles, and its Delta the change in them.
	do
		local motion = {}
		local function state(input)
			motion[input] = motion[input]
				or { acceleration = Vector3.zero, gravity = Vector3.zero, rotation = CFrame.identity, turn = Vector3.zero }
			return motion[input]
		end
		local function reading(kind, position, delta)
			return host.inputObject(input, {
				KeyCode = Enum.KeyCode:FromValue(0),
				UserInputType = kind,
				UserInputState = Enum.UserInputState.Change,
				Position = position,
				Delta = delta or Vector3.zero,
			})
		end
		local function angles(cf)
			return Vector3.new(cf:ToEulerAnglesXYZ())
		end
		local Accelerometer, Gyro = Enum.UserInputType.Accelerometer, Enum.UserInputType.Gyro
		method("UserInputService", "GetDeviceAcceleration", function(input)
			return reading(Accelerometer, state(input).acceleration)
		end)
		method("UserInputService", "GetDeviceGravity", function(input)
			return reading(Accelerometer, state(input).gravity)
		end)
		method("UserInputService", "GetDeviceRotation", function(input)
			local s = state(input)
			return reading(Gyro, angles(s.rotation), s.turn), s.rotation
		end)
		function headless.motion(player, readings)
			assert(type(readings) == "table", "Expected a table of sensor readings")
			local a, g, r = readings.acceleration, readings.gravity, readings.rotation
			assert(a == nil or typeof(a) == "Vector3", "acceleration must be a Vector3")
			assert(g == nil or typeof(g) == "Vector3", "gravity must be a Vector3")
			assert(r == nil or typeof(r) == "CFrame", "rotation must be a CFrame")
			local input = headless.clientGame(player):GetService("UserInputService")
			assert(a == nil or input.AccelerometerEnabled, "Acceleration needs AccelerometerEnabled on the client")
			assert(g == nil or input.AccelerometerEnabled or input.GyroscopeEnabled, "Gravity needs a device sensor")
			assert(r == nil or input.GyroscopeEnabled, "Rotation needs GyroscopeEnabled on the client")
			local s = state(input)
			host.onClient(player, function()
				if a then
					s.acceleration = a
					input.DeviceAccelerationChanged:fire(reading(Accelerometer, a))
				end
				if g then
					s.gravity = g
					input.DeviceGravityChanged:fire(reading(Accelerometer, g))
				end
				if r then
					s.turn = angles(r) - angles(s.rotation)
					s.rotation = r
					input.DeviceRotationChanged:fire(reading(Gyro, angles(r), s.turn), r)
				end
			end)
		end
	end
	-- Touch input on a TouchEnabled client. Each finger is an InputObject firing
	-- TouchStarted, TouchMoved and TouchEnded with InputBegan, InputChanged and
	-- InputEnded. Gestures fire on UserInputService and on every GuiObject under
	-- the first finger. A gesture counts as processed when an Active object is under
	-- it and some GuiObject in that ScreenGui has read the gesture's event.
	local listened = {}
	for _, key in { "TouchTap", "TouchLongPress", "TouchPan", "TouchPinch", "TouchRotate", "TouchSwipe" } do
		property("GuiObject", key, function(o)
			listened[o] = listened[o] or {}
			listened[o][key] = true
			return host.event(o, key)
		end)
	end
	host.guiClick = guiClick
	local function touchClient(player)
		local world = headless.clientGame(player)
		local input = world:GetService("UserInputService")
		assert(input.TouchEnabled, "Touch input needs a client whose UserInputService.TouchEnabled is true")
		return world, input
	end
	local function sinks(list, key)
		for _, obj in list do
			if obj.Active or obj:IsA("GuiButton") then
				local screen = obj:FindFirstAncestorOfClass("ScreenGui")
				for _, other in if screen then screen:GetDescendants() else {} do
					if listened[other] and listened[other][key] then
						return true
					end
				end
				return false
			end
		end
		return false
	end
	local function fingers(input, positions, state, key, sunk, moved)
		local event = if state == Enum.UserInputState.Begin
			then input.InputBegan
			elseif state == Enum.UserInputState.End then input.InputEnded
			else input.InputChanged
		for i, at in positions do
			local from = moved and moved[i] or at
			input[key]:fire(host.inputObject(input, {
				KeyCode = Enum.KeyCode:FromValue(0),
				UserInputType = Enum.UserInputType.Touch,
				UserInputState = state,
				Position = Vector3.new(at.X, at.Y, 0),
				Delta = Vector3.new(at.X - from.X, at.Y - from.Y, 0),
			}), sunk)
			event:fire(host.inputObject(input, {
				KeyCode = Enum.KeyCode:FromValue(0),
				UserInputType = Enum.UserInputType.Touch,
				UserInputState = state,
				Position = Vector3.new(at.X, at.Y, 0),
				Delta = Vector3.new(at.X - from.X, at.Y - from.Y, 0),
			}), sunk)
		end
	end
	-- Taps one or more fingers at once: the touches, TouchTap, TouchTapInWorld and
	-- GuiObject.TouchTap, and a tap on a GuiButton clicks and activates it.
	function headless.tap(player, ...)
		local positions = { ... }
		assert(positions[1] and typeof(positions[1]) == "Vector2", "Expected Vector2 positions")
		local _, input = touchClient(player)
		host.active(player)
		host.onClient(player, function()
			local list, _, sunk = guiUnderMouse(input, positions[1])
			local data = { UserInputType = Enum.UserInputType.Touch, KeyCode = Enum.KeyCode:FromValue(0) }
			fingers(input, positions, Enum.UserInputState.Begin, "TouchStarted", sunk)
			guiClick(input, data, true, positions[1])
			fingers(input, positions, Enum.UserInputState.End, "TouchEnded", sunk)
			guiClick(input, data, false, positions[1])
			for _, obj in list do
				obj.TouchTap:fire(table.clone(positions))
			end
			input.TouchTap:fire(table.clone(positions), sunk)
			input.TouchTapInWorld:fire(positions[1], sunk)
		end)
	end
	local GESTURES = { Pan = true, Pinch = true, Rotate = true, LongPress = true, Swipe = true, Drag = true }
	-- Performs a gesture over options.duration seconds (0.25 by default) from
	-- options.positions, or options.position for one finger.
	function headless.gesture(player, kind, options)
		assert(GESTURES[kind], "Expected a gesture: Pan, Pinch, Rotate, LongPress, Swipe or Drag")
		options = options or {}
		local _, input = touchClient(player)
		host.active(player)
		local start = options.positions or { options.position or Vector2.zero }
		local duration = options.duration or 0.25
		local center = Vector2.zero
		for _, at in start do
			center += at / #start
		end
		local finish, velocity, amount = {}, nil, nil
		for i, at in start do
			local offset = at - center
			if kind == "Pan" then
				assert(typeof(options.translation) == "Vector2", "A pan needs a Vector2 translation")
				finish[i] = at + options.translation
			elseif kind == "Pinch" then
				assert(type(options.scale) == "number", "A pinch needs a scale")
				finish[i] = center + offset * options.scale
			elseif kind == "Rotate" then
				assert(type(options.rotation) == "number", "A rotation needs a number of degrees")
				local r = math.rad(options.rotation)
				finish[i] = center
					+ Vector2.new(offset.X * math.cos(r) - offset.Y * math.sin(r), offset.X * math.sin(r) + offset.Y * math.cos(r))
			elseif kind == "Swipe" or kind == "Drag" then
				assert(
					typeof(options.direction) == "EnumItem" and options.direction.EnumType == Enum.SwipeDirection,
					"A swipe or drag needs a SwipeDirection"
				)
				local step = ({ Up = Vector2.new(0, -1), Down = Vector2.new(0, 1), Left = Vector2.new(-1, 0), Right = Vector2.new(1, 0) })[options.direction.Name]
					or Vector2.zero
				finish[i] = at + step * 100
			else
				finish[i] = at
			end
		end
		if kind == "Pan" then
			amount, velocity = options.translation, options.translation / duration
		elseif kind == "Pinch" then
			amount, velocity = options.scale, (options.scale - 1) / duration
		elseif kind == "Rotate" then
			amount, velocity = options.rotation, options.rotation / duration
		end
		local key = if kind == "Drag" then nil else "Touch" .. kind
		local function fire(state, positions)
			local list, _, sunk = guiUnderMouse(input, start[1])
			local processed = key ~= nil and sinks(list, key)
			local args
			if kind == "Pan" then
				local moved = if state == Enum.UserInputState.Begin then Vector2.zero else amount
				args = { table.clone(positions), moved, if state == Enum.UserInputState.Begin then Vector2.zero else velocity, state }
			elseif kind == "Pinch" or kind == "Rotate" then
				local begin = state == Enum.UserInputState.Begin
				args = { table.clone(positions), if begin then (if kind == "Pinch" then 1 else 0) else amount, if begin then 0 else velocity, state }
			elseif kind == "LongPress" then
				args = { table.clone(positions), state }
			else
				args = { options.direction, #start }
			end
			local service = if kind == "Drag" then "TouchDrag" else key
			local values = table.clone(args)
			table.insert(values, processed)
			input[service]:fire(table.unpack(values))
			if key then
				for _, obj in list do
					obj[key]:fire(table.unpack(args))
				end
			end
			return sunk
		end
		host.onClient(player, function()
			local sunk = select(3, guiUnderMouse(input, start[1]))
			local drags = #start == 1 and host.guiDrag.target(input, start[1])
			if drags then
				host.guiDrag.press(input, drags, start[1].X // 1, start[1].Y // 1)
			end
			fingers(input, start, Enum.UserInputState.Begin, "TouchStarted", sunk)
			if kind ~= "Swipe" and kind ~= "Drag" then
				fire(Enum.UserInputState.Begin, start)
			end
		end)
		env.task.wait(duration)
		host.onClient(player, function()
			host.guiDrag.move(input, finish[1].X // 1, finish[1].Y // 1)
			host.guiDrag.release(input, finish[1].X // 1, finish[1].Y // 1)
			local sunk = select(3, guiUnderMouse(input, start[1]))
			if kind == "LongPress" then
				fingers(input, finish, Enum.UserInputState.End, "TouchEnded", sunk)
				fire(Enum.UserInputState.End, finish)
				return
			end
			fingers(input, finish, Enum.UserInputState.Change, "TouchMoved", sunk, start)
			if kind == "Drag" then
				fire(nil, finish)
			end
			if kind == "Swipe" or kind == "Drag" then
				fingers(input, finish, Enum.UserInputState.End, "TouchEnded", sunk)
				if kind == "Swipe" then
					fire(nil, finish)
				end
				return
			end
			fire(Enum.UserInputState.Change, finish)
			fingers(input, finish, Enum.UserInputState.End, "TouchEnded", sunk)
			fire(Enum.UserInputState.End, finish)
		end)
	end
	-- Gamepad selection. Setting GuiService.SelectedObject fires SelectionLost and
	-- SelectionGained, and SelectionChanged up from the old and new selections. A
	-- navigation gamepad's D-pad moves the selection to the object named by
	-- NextSelection in that direction, or else to the nearest selectable object that
	-- way by the estimated layout, within the newest selection group holding the
	-- selection; ButtonA activates a selected GuiButton.
	local afterSelected, lastSelected = host.afterWrite.SelectedObject, {}
	host.afterWrite.SelectedObject = function(gs, new, ...)
		if afterSelected then
			afterSelected(gs, new, ...)
		end
		local old = lastSelected[gs]
		if gs.ClassName ~= "GuiService" or new == old then
			return
		end
		lastSelected[gs] = new
		if old then
			old.SelectionLost:fire()
		end
		if new then
			new.SelectionGained:fire()
		end
		local seen = {}
		for _, start in { new, old } do
			local node = start
			while node and node:IsA("GuiBase2d") do
				if not seen[node] then
					seen[node] = true
					node.SelectionChanged:fire(node == new, old, new)
				end
				node = node.Parent
			end
		end
	end
	local function shown(obj)
		local node = obj
		while node do
			if node:IsA("PlayerGui") then
				return true
			elseif node:IsA("GuiObject") and not node.Visible or node:IsA("ScreenGui") and not node.Enabled then
				return false
			end
			node = node.Parent
		end
		return false
	end
	local function selectable(obj)
		return typeof(obj) == "Instance" and obj:IsA("GuiObject") and obj.Selectable and shown(obj)
	end
	method("GuiService", "Select", function(gs, parent)
		if typeof(parent) ~= "Instance" then
			error(`Unable to cast {typeof(parent)} to Instance`, 2)
		end
		if not (parent:IsA("PlayerGui") or parent:FindFirstAncestorOfClass("PlayerGui")) then
			return
		end
		local best
		for _, obj in parent:GetDescendants() do
			if selectable(obj) and (best == nil or obj.SelectionOrder < best.SelectionOrder) then
				best = obj
			end
		end
		if best then
			gs.SelectedObject = best
		end
	end)
	local groups = {}
	local function groupName(name)
		if type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 3)
		end
	end
	local function addGroup(gs, name, group)
		groups[gs] = groups[gs] or {}
		for i, g in groups[gs] do
			if g.name == name then
				table.remove(groups[gs], i)
				break
			end
		end
		group.name = name
		table.insert(groups[gs], group)
	end
	method("GuiService", "AddSelectionParent", function(gs, name, parent)
		groupName(name)
		if typeof(parent) ~= "Instance" then
			error(`Unable to cast {typeof(parent)} to Instance`, 2)
		end
		addGroup(gs, name, { parent = parent })
	end)
	method("GuiService", "AddSelectionTuple", function(gs, name, ...)
		groupName(name)
		addGroup(gs, name, { list = { ... } })
	end)
	method("GuiService", "RemoveSelectionGroup", function(gs, name)
		groupName(name)
		for i, g in groups[gs] or {} do
			if g.name == name then
				table.remove(groups[gs], i)
				return
			end
		end
	end)
	local function members(group)
		if group.list then
			return group.list
		end
		return if group.parent.Parent then group.parent:GetDescendants() else {}
	end
	local DIRECTIONS = {
		[Enum.KeyCode.DPadUp] = { "NextSelectionUp", Vector2.new(0, -1) },
		[Enum.KeyCode.DPadDown] = { "NextSelectionDown", Vector2.new(0, 1) },
		[Enum.KeyCode.DPadLeft] = { "NextSelectionLeft", Vector2.new(-1, 0) },
		[Enum.KeyCode.DPadRight] = { "NextSelectionRight", Vector2.new(1, 0) },
	}
	local function center(obj)
		return layout(obj, false) + layout(obj, true) / 2
	end
	local function navigate(world, input, data)
		local gs = world:GetService("GuiService")
		local current = gs.SelectedObject
		if not current or not gs.GuiNavigationEnabled or (navigation[input] or {})[data.UserInputType] == false then
			return false
		end
		if data.KeyCode == Enum.KeyCode.ButtonA then
			if current:IsA("GuiButton") then
				current.Activated:fire(data, 0)
			end
			return true
		end
		local dir = DIRECTIONS[data.KeyCode]
		if not dir then
			return false
		end
		local target = current[dir[1]]
		if not selectable(target) then
			target = nil
			local pool
			for i = #(groups[gs] or {}), 1, -1 do
				local list = members(groups[gs][i])
				if table.find(list, current) then
					pool = list
					break
				end
			end
			if not pool then
				local gui = current:FindFirstAncestorOfClass("PlayerGui")
				pool = if gui then gui:GetDescendants() else {}
			end
			host.limit("approximateLayout")
			local from, best = center(current), math.huge
			for _, obj in pool do
				if obj ~= current and selectable(obj) then
					local d = center(obj) - from
					local along = d:Dot(dir[2])
					if along > 0 then
						local score = along + 2 * (d - dir[2] * along).Magnitude
						if score < best then
							target, best = obj, score
						end
					end
				end
			end
		end
		if target then
			gs.SelectedObject = target
		end
		return true
	end
	-- GuiService's player settings come from headless.guiSettings(player, values) on that
	-- player's client and keep Roblox's defaults elsewhere. The navigation switches are
	-- writable and on by default. Text is not scaled by PreferredTextSize, and no touch
	-- thumbstick or jump button is simulated for TouchControlsEnabled to hide.
	do
		local derive, expect, stored = host.derivedProps.derive, host.derivedProps.expect, host.derivedProps.stored
		local SETTINGS = {
			PreferredTextSize = { Enum.PreferredTextSize.Medium, Enum.PreferredTextSize },
			PreferredTransparency = { 1, "number" },
			ReducedMotionEnabled = { false, "boolean" },
			ViewportDisplaySize = { Enum.DisplaySize.Medium, Enum.DisplaySize },
		}
		local chosen = {}
		local entries = {}
		for key, spec in SETTINGS do
			entries[key] = {
				function(gs)
					local v = (chosen[gs] or {})[key]
					if v == nil then
						return spec[1]
					end
					return v
				end,
			}
		end
		for _, key in { "GuiNavigationEnabled", "AutoSelectGuiEnabled", "CoreGuiNavigationEnabled", "TouchControlsEnabled" } do
			entries[key] = {
				stored(key, true),
				function(_, v)
					expect(key, "boolean", v)
				end,
			}
		end
		derive("GuiService", entries)
		function headless.guiSettings(player, values)
			assert(type(values) == "table", "Expected a table of GuiService settings")
			for key, v in values do
				local spec = SETTINGS[key]
				assert(spec, `{key} is not a GuiService setting`)
				local ok = if type(spec[2]) == "string" then typeof(v) == spec[2] else typeof(v) == "EnumItem" and v.EnumType == spec[2]
				assert(ok, `{key} expects {tostring(spec[2])}`)
				assert(key ~= "PreferredTransparency" or (v >= 0 and v <= 1), "PreferredTransparency must be between 0 and 1")
			end
			local gs = headless.clientGame(player):GetService("GuiService")
			host.onClient(player, function()
				for key, v in values do
					chosen[gs] = chosen[gs] or {}
					if chosen[gs][key] ~= v and gs[key] ~= v then
						chosen[gs][key] = v
						host.event(gs, key):fire()
						host.event(gs, "Changed"):fire(key)
					end
				end
			end)
		end
		-- With AutoSelectGuiEnabled, the gamepad Select button or the Backslash key
		-- selects the selectable object in the PlayerGui with the lowest SelectionOrder,
		-- and clears the selection when there is one, as entering and leaving GUI
		-- navigation does.
		function host.autoSelect(world, input, data)
			local gs = world:GetService("GuiService")
			local player = world:GetService("Players").LocalPlayer
			local gui = player and player:FindFirstChildOfClass("PlayerGui")
			if not gui or not gs.GuiNavigationEnabled or not gs.AutoSelectGuiEnabled then
				return false
			elseif isGamepad(data.UserInputType) and (navigation[input] or {})[data.UserInputType] == false then
				return false
			end
			if gs.SelectedObject then
				gs.SelectedObject = nil
			else
				gs:Select(gui)
			end
			return true
		end
	end
	-- PreferredInput follows the player's most recent interaction with a gamepad or
	-- with the keyboard and mouse, as Roblox documents; on a client without a
	-- keyboard and mouse, their input changes nothing.
	local function interacted(input, gamepad)
		local want = if gamepad then Enum.PreferredInput.Gamepad else Enum.PreferredInput.KeyboardAndMouse
		if (gamepad or input.KeyboardEnabled or input.MouseEnabled) and input.PreferredInput ~= want then
			input.PreferredInput = want
		end
	end
	host.interacted = interacted
	-- Runs the actions bound to an input, highest priority and newest first, until
	-- one does not pass. Returns whether one sank it.
	local function dispatch(cas, data, state)
		local bound = {}
		for _, action in actions[cas] or {} do
			if table.find(action.keys, data.KeyCode) or table.find(action.keys, data.UserInputType) then
				table.insert(bound, action)
			end
		end
		table.sort(bound, function(a, b)
			if a.priority ~= b.priority then
				return a.priority > b.priority
			end
			return a.order > b.order
		end)
		for _, action in bound do
			if action.fn(action.name, state, data) ~= Enum.ContextActionResult.Pass then
				return true
			end
		end
		return false
	end
	-- Moves a gamepad thumbstick on the player's client to a position in the unit
	-- square, up and right positive, from `gamepad` (Gamepad1 unless given), which
	-- connects first if needed. Bound actions get it with UserInputState.Change, and
	-- then InputChanged fires; Vector2.zero returns the stick to rest.
	function headless.thumbstick(player, stick, position, gamepad)
		assert(
			stick == Enum.KeyCode.Thumbstick1 or stick == Enum.KeyCode.Thumbstick2,
			"Expected Enum.KeyCode.Thumbstick1 or Thumbstick2"
		)
		assert(
			typeof(position) == "Vector2" and math.abs(position.X) <= 1 and math.abs(position.Y) <= 1,
			"Expected a Vector2 position with components from -1 to 1"
		)
		gamepad = gamepad or Enum.UserInputType.Gamepad1
		headless.gamepad(player, gamepad, true)
		local world = headless.clientGame(player)
		local input = world:GetService("UserInputService")
		host.active(player)
		local pad = inputs(input).pads[gamepad]
		local last = pad[stick] and pad[stick].Position or Vector3.zero
		local at = Vector3.new(position.X, position.Y, 0)
		local data = host.inputObject(input, {
			KeyCode = stick,
			UserInputType = gamepad,
			UserInputState = Enum.UserInputState.Change,
			Position = at,
			Delta = at - last,
		})
		pad[stick] = data
		host.onClient(player, function()
			interacted(input, true)
			local sink = dispatch(world:GetService("ContextActionService"), data, Enum.UserInputState.Change)
			input.InputChanged:fire(data, sink)
		end)
	end
	-- Sends input to the player's client: a KeyCode from the keyboard, a mouse
	-- button UserInputType, or a gamepad KeyCode from `gamepad` (Gamepad1 unless
	-- given), which connects first if needed.
	function headless.key(player, key, down, gamepad)
		local world = headless.clientGame(player)
		local input = world:GetService("UserInputService")
		host.active(player)
		local state = if down then Enum.UserInputState.Begin else Enum.UserInputState.End
		local data = host.inputObject(input, {
			KeyCode = key,
			UserInputType = Enum.UserInputType.Keyboard,
			UserInputState = state,
			Position = Vector3.zero,
			Delta = Vector3.zero,
		})
		local own = inputs(input)
		local list = own.keys
		if typeof(key) == "EnumItem" and key.EnumType == Enum.UserInputType then
			assert(MOUSE_BUTTONS[key], "Expected a KeyCode or a mouse button UserInputType")
			local at = headless.mouseLocation or Vector2.zero
			data.KeyCode, data.UserInputType, data.Position = Enum.KeyCode:FromValue(0), key, Vector3.new(at.X, at.Y, 0)
			list = own.mouse
		elseif gamepad ~= nil or table.find(GAMEPAD_KEYS, key) then
			gamepad = gamepad or Enum.UserInputType.Gamepad1
			headless.gamepad(player, gamepad, true)
			data.UserInputType = gamepad
			own.pads[gamepad][key] = data
			list = nil
		end
		if list then
			local i = present(list, if list == own.mouse then data.UserInputType else key)
			if i then
				table.remove(list, i)
			end
			if down then
				table.insert(list, data)
			end
		end
		-- F10 asks for better graphics and Shift+F10 for worse.
		if down and key == Enum.KeyCode.F10 and data.UserInputType == Enum.UserInputType.Keyboard then
			local shifted = present(own.keys, Enum.KeyCode.LeftShift) or present(own.keys, Enum.KeyCode.RightShift)
			host.onClient(player, function()
				world.GraphicsQualityChangeRequest:fire(not shifted)
			end)
		end
		local cas = world:GetService("ContextActionService")
		local typing = data.UserInputType == Enum.UserInputType.Keyboard and focusedBox(input)
		if data.UserInputType == Enum.UserInputType.Keyboard and not typing and host.chatBarKey(world, input, key, down) then
			host.onClient(player, function()
				interacted(input, false)
				local e = if down then input.InputBegan else input.InputEnded
				e:fire(data, true)
			end)
			return
		end
		host.onClient(player, function()
			interacted(input, isGamepad(data.UserInputType))
			if typing then
				if down and key == Enum.KeyCode.Return then
					if host.keyboardShown(input) then
						typing.ReturnPressedFromOnScreenKeyboard:fire()
					end
					release(input, typing, true, data)
				end
				local e = if down then input.InputBegan else input.InputEnded
				e:fire(data, true)
				return
			end
			local overGui = data.UserInputType ~= Enum.UserInputType.Keyboard
				and MOUSE_BUTTONS[data.UserInputType]
				and guiClick(input, data, down)
			-- ButtonA presses what the gamepad cursor is over.
			if host.gamepadCursor(input) and data.KeyCode == Enum.KeyCode.ButtonA then
				local at = headless.mouseLocation or Vector2.zero
				overGui = guiClick(input, host.inputObject(input, {
					KeyCode = Enum.KeyCode:FromValue(0),
					UserInputType = Enum.UserInputType.MouseButton1,
					UserInputState = state,
					Position = Vector3.new(at.X, at.Y, 0),
					Delta = Vector3.zero,
				}), down)
			end
			-- Gamepad selection takes a press before context actions do, so a selected
			-- button's ButtonA does not also jump.
			local navigated = down and not overGui and isGamepad(data.UserInputType) and navigate(world, input, data)
			local pressed = overGui and isGamepad(data.UserInputType)
			local sink = not navigated and not pressed and dispatch(cas, data, state)
			if not sink and not navigated and not pressed then
				activate(cas, data, down)
			end
			if not sink and down and not navigated and (data.KeyCode == Enum.KeyCode.ButtonSelect or data.KeyCode == Enum.KeyCode.BackSlash) then
				navigated = host.autoSelect(world, input, data)
			end
			if data.UserInputType == Enum.UserInputType.Keyboard then
				mouseKey(world, key, down)
				host.controllerKey(world, key, down)
			end
			local e = if down then input.InputBegan else input.InputEnded
			e:fire(data, sink or overGui == true or navigated == true)
			if data.UserInputType ~= Enum.UserInputType.Keyboard then
				mouseEvent(player, data.UserInputType, down)
			end
		end)
	end
	local ui = {}
	method("StarterGui", "SetCore", function(s, key, data)
		ui[s] = ui[s] or {}
		ui[s][key] = data
	end)
	method("StarterGui", "GetCore", function(s, key)
		return (ui[s] or {})[key]
	end)
	-- Text size is estimated: each character is 0.55 of the text size wide, and text
	-- wraps at the width limit.
	local function measure(str, height, width)
		host.limit("estimatedText")
		local w = (utf8.len(str) or #str) * height * 0.55
		return Vector2.new(math.min(width, w), math.max(1, math.ceil(w / math.max(1, width))) * height)
	end
	method("TextService", "GetTextSize", function(_, str, height, font, limit)
		return measure(str, height, limit.X)
	end)
	-- A Width of 0 does not wrap, and rich text is measured without its tags.
	local ENTITIES = { lt = "<", gt = ">", quot = '"', apos = "'", amp = "&" }
	method("TextService", "GetTextBoundsAsync", function(_, params)
		if params == nil then
			error("Argument 1 missing or nil", 2)
		elseif typeof(params) ~= "Instance" or params.ClassName ~= "GetTextBoundsParams" then
			error(`Unable to cast {typeof(params)} to GetTextBoundsParams`, 2)
		end
		local text = params.Text
		if params.RichText then
			text = string.gsub(string.gsub(text, "<[^>]*>", ""), "&(%a+);", ENTITIES)
		end
		local width = if params.Width > 0 then params.Width else math.huge
		return measure(text, params.Size, width)
	end)
	-- Text objects report what they would render. LocalizedText is the Text,
	-- translated on a client when AutoLocalize is on for the object and its GUI
	-- ancestors; ContentText is that text without rich text markup. TextBounds and
	-- TextFits use the text size estimate for objects under a PlayerGui, where Roblox
	-- renders them, and are zero and false elsewhere. Font follows FontFace. No text is
	-- shaped, so OpenTypeFeaturesError stays empty, as on a label Roblox has not drawn.
	do
		local derive, expect = host.derivedProps.derive, host.derivedProps.expect
		local TAGS = {
			b = true, i = true, u = true, s = true, font = true, stroke = true, mark = true,
			uc = true, uppercase = true, sc = true, smallcaps = true,
		}
		local function stripped(text)
			text = string.gsub(text, "<!%-%-.-%-%->", "")
			text = string.gsub(text, "<br%s*/?>", "\n")
			text = string.gsub(text, "<(/?)(%a+)([^>]*)>", function(_, name)
				return if TAGS[string.lower(name)] then "" else nil
			end)
			return (string.gsub(text, "&(%a+);", ENTITIES))
		end
		local function localized(o)
			local root = o:FindFirstAncestorOfClass("DataModel")
			local gui = o:FindFirstAncestorOfClass("PlayerGui")
			local player = gui and gui.Parent
			-- A new object's default text is not localized until something shows it.
			if root == nil and (o.Text == "Label" or o.Text == "Button") then
				return ""
			end
			if root == nil or root == game or not (player and player:IsA("Player")) then
				return o.Text
			end
			local at = o
			while at and at:IsA("GuiBase2d") do
				if not at.AutoLocalize then
					return o.Text
				end
				at = at.Parent
			end
			return host.autoLocalize(o, player, o.Text)
		end
		local function content(o)
			local text = localized(o)
			text = if text == "" then o.Text else text
			return if o.RichText then stripped(text) else text
		end
		local function measured(text, size, width, lineHeight)
			local w, h = 0, 0
			for _, line in string.split(text, "\n") do
				local b = measure(line, size, width)
				w, h = math.max(w, b.X), h + b.Y * lineHeight
			end
			return Vector2.new(w, h)
		end
		-- A UITextSizeConstraint keeps the text size within MinTextSize and MaxTextSize.
		local function sizeRange(o)
			local limit = o:FindFirstChildOfClass("UITextSizeConstraint")
			if not limit then
				return nil, nil
			end
			return limit.MinTextSize, limit.MaxTextSize
		end
		local function textSize(o)
			local lo, hi = sizeRange(o)
			return if lo then math.clamp(o.TextSize, lo, math.max(lo, hi)) else o.TextSize
		end
		-- TextScaled picks the largest whole size up to 100 that fits, within the
		-- constraint's range, or else the constraint's least size.
		local function bounds(o)
			if not o:FindFirstAncestorOfClass("PlayerGui") then
				return nil
			end
			local text, area = content(o), o.AbsoluteSize
			local width = if o.TextWrapped or o.TextScaled then area.X else math.huge
			if o.TextScaled then
				local lo, hi = sizeRange(o)
				for size = math.min(100, math.floor(hi or 100)), math.max(1, math.ceil(lo or 1)), -1 do
					local b = measured(text, size, width, o.LineHeight)
					if b.X <= area.X and b.Y <= area.Y then
						return b
					end
				end
				if lo then
					return measured(text, math.max(1, lo), width, o.LineHeight)
				end
			end
			return measured(text, textSize(o), width, o.LineHeight)
		end
		-- The text's size at its TextSize within a width, for AutomaticSize.
		function host.textExtent(o, width)
			return measured(content(o), textSize(o), width, o.LineHeight)
		end
		local fonts
		local function faceKey(face)
			return `{string.lower(face.Family)}|{face.Weight.Name}|{face.Style.Name}`
		end
		local function fontOf(face)
			if not fonts then
				fonts = {}
				for _, item in Enum.Font:GetEnumItems() do
					local ok, f = pcall(Font.fromEnum, item)
					if ok and not fonts[faceKey(f)] then
						fonts[faceKey(f)] = item
					end
				end
			end
			return fonts[faceKey(face)] or Enum.Font.Unknown
		end
		local entries = {
			LocalizedText = { localized },
			ContentText = { content },
			TextBounds = {
				function(o)
					return bounds(o) or Vector2.zero
				end,
			},
			TextFits = {
				function(o)
					local b = bounds(o)
					local area = o.AbsoluteSize
					return b ~= nil and b.X <= area.X + 1e-3 and b.Y <= area.Y + 1e-3
				end,
			},
			Font = {
				function(o)
					return fontOf(o.FontFace)
				end,
				function(o, v)
					local item = if typeof(v) == "EnumItem" and v.EnumType == Enum.Font then v
						elseif type(v) == "string" then Enum.Font:FromName(v)
						elseif type(v) == "number" then Enum.Font:FromValue(v)
						else nil
					if not item or item == Enum.Font.Unknown then
						error(`Unable to assign property Font. Invalid value {tostring(v)} for enum Font`, 0)
					end
					o.FontFace = Font.fromEnum(item)
					return true
				end,
			},
			OpenTypeFeaturesError = {
				function()
					return ""
				end,
			},
		}
		for _, class in { "TextLabel", "TextButton", "TextBox" } do
			derive(class, entries)
		end
		local function stored(key, default)
			return {
				function(o)
					local ok, v = pcall(host.rawGet, o, key)
					return if ok then v else default
				end,
				function(_, v)
					expect(key, "number", v)
				end,
			}
		end
		derive("TextBox", {
			CursorPosition = stored("CursorPosition", 1),
			SelectionStart = stored("SelectionStart", -1),
		})
	end
	-- The offset for the player's PreferredTextSize, which is Medium (no offset) unless
	-- a test sets headless.textSizeOffset.
	method("TextService", "GetTextSizeOffsetAsync", function()
		return headless.textSizeOffset or 0
	end)
	-- Font families come from headless.fontFamilies[assetId], a {Name, Faces} table
	-- whose faces are {Name, Weight, Style}. The first lookup of a family yields one
	-- frame; later ones return at once. A family without a fixture is not found.
	local families = {}
	method("TextService", "GetFamilyInfoAsync", function(_, id)
		if type(id) ~= "string" then
			error(`Unable to cast {typeof(id)} to ContentId`, 2)
		end
		local fixture = (headless.fontFamilies or {})[id]
		if not families[id] then
			env.task.wait()
			if not fixture then
				host.limit("missingFontFamily")
				error("Request asset was not found", 2)
			end
			families[id] = true
		end
		local faces = {}
		for _, face in fixture.Faces or {} do
			table.insert(faces, {
				Name = face.Name or "Regular",
				Weight = face.Weight or Enum.FontWeight.Regular,
				Style = face.Style or Enum.FontStyle.Normal,
			})
		end
		return { Name = assert(fixture.Name, "headless.fontFamilies entries need a Name"), Faces = faces }
	end)
	-- Text filtering never reaches Roblox. Text passes through unless headless.filter
	-- lists words to mask with one # per character, case-insensitively, or is a
	-- function(text, fromUserId, toUserId) that returns the filtered text; toUserId is
	-- nil for broadcast text. Every request is appended to headless.filtered.
	headless.filtered = {}
	local function mask(text, fromUserId, toUserId)
		local rule = headless.filter
		if type(rule) == "function" then
			return tostring(rule(text, fromUserId, toUserId))
		end
		local lower = string.lower(text)
		for _, word in rule or {} do
			word = string.lower(word)
			local at = 1
			while #word > 0 do
				local i, j = string.find(lower, word, at, true)
				if not i then
					break
				end
				local hidden = string.rep("#", utf8.len(string.sub(text, i, j)) or (j - i + 1))
				text = string.sub(text, 1, i - 1) .. hidden .. string.sub(text, j + 1)
				lower = string.sub(lower, 1, i - 1) .. hidden .. string.sub(lower, j + 1)
				at = i + #hidden
			end
		end
		return text
	end
	local function online(id)
		local player = game:GetService("Players"):GetPlayerByUserId(id)
		if not player then
			error("Player " .. tostring(id) .. " is not on this server", 3)
		end
		return player
	end
	method("TextService", "FilterStringAsync", function(_, text, fromUserId, context)
		fromUserId = host.userIdOf(fromUserId)
		assert(type(text) == "string", "Unable to cast value to std::string")
		online(fromUserId)
		context = context or Enum.TextFilterContext.PrivateChat
		table.insert(
			headless.filtered,
			{ method = "FilterStringAsync", text = text, fromUserId = fromUserId, context = context }
		)
		env.task.wait()
		return host.filterResult(text, fromUserId)
	end)
	function host.filterText(text, fromUserId)
		return mask(text, fromUserId, nil)
	end
	function host.filterResult(text, fromUserId)
		local result = {}
		function result:GetNonChatStringForBroadcastAsync()
			env.task.wait()
			return mask(text, fromUserId, nil)
		end
		function result:GetNonChatStringForUserAsync(toUserId)
			toUserId = host.userIdOf(toUserId)
			env.task.wait()
			return mask(text, fromUserId, toUserId)
		end
		-- Deprecated: Roblox now returns an empty string.
		function result:GetChatForUserAsync()
			return ""
		end
		return host.guise(result, "TextFilterResult")
	end
	-- Roblox no longer supports this method. Translations come from
	-- headless.textTranslations: [language][text] = translation, or a
	-- function(text, language) returning one or nil. Locales count by their language,
	-- the part before any "-", and the source language is the sender's.
	method("TextService", "FilterAndTranslateStringAsync", function(_, text, fromUserId, locales, context)
		fromUserId = host.userIdOf(fromUserId)
		if type(text) ~= "string" then
			error(`Unable to cast {typeof(text)} to string`, 2)
		elseif type(locales) ~= "table" then
			error(`Unable to cast {typeof(locales)} to Array`, 2)
		end
		local sender = online(fromUserId)
		context = context or Enum.TextFilterContext.PrivateChat
		local function language(locale)
			if type(locale) ~= "string" then
				error(`Unable to cast {typeof(locale)} to string`, 3)
			end
			return (string.lower(locale):match("^[^-_]+")) or ""
		end
		local source = language(sender.LocaleId)
		local translations = {}
		for _, locale in locales do
			local lang = language(locale)
			if lang ~= source and not translations[lang] then
				local fixture = headless.textTranslations
				local translated = if type(fixture) == "function"
					then fixture(text, lang)
					elseif type(fixture) == "table" and type(fixture[lang]) == "table" then fixture[lang][text]
					else nil
				if translated ~= nil then
					translations[lang] = host.filterResult(tostring(translated), fromUserId)
				end
			end
		end
		table.insert(headless.filtered, {
			method = "FilterAndTranslateStringAsync",
			text = text,
			fromUserId = fromUserId,
			context = context,
			targetLocales = table.clone(locales),
		})
		env.task.wait()
		local result = {
			SourceLanguage = source,
			SourceText = host.filterResult(text, fromUserId),
		}
		function result:GetTranslationForLocale(locale)
			return translations[language(locale)]
		end
		function result:GetTranslations()
			return table.clone(translations)
		end
		return host.guise(result, "TextFilterTranslatedResult")
	end)
	method("Chat", "FilterStringAsync", function(_, text, from, to)
		assert(type(text) == "string", "Unable to cast value to std::string")
		from, to = online(from.UserId), online(to.UserId)
		table.insert(
			headless.filtered,
			{ method = "Chat:FilterStringAsync", text = text, fromUserId = from.UserId, toUserId = to.UserId }
		)
		env.task.wait()
		return mask(text, from.UserId, to.UserId)
	end)
	method("Chat", "FilterStringForBroadcast", function(_, text, from)
		assert(type(text) == "string", "Unable to cast value to std::string")
		from = online(from.UserId)
		table.insert(
			headless.filtered,
			{ method = "FilterStringForBroadcast", text = text, fromUserId = from.UserId }
		)
		env.task.wait()
		return mask(text, from.UserId, nil)
	end)
	-- Text chat through TextChatService. The worker is the only server: a client's
	-- TextChannel:SendAsync reaches the server on the next frame and goes on to the
	-- active clients of the channel's TextSources, filtered for each by headless.filter.
	-- headless.chatDisabled[userId] = true turns a user's chat off, as parental
	-- controls would. Accepted messages are appended to headless.chatMessages.
	do
		headless.chatDisabled = {}
		headless.chatMessages = {}
		headless.chatGroups = {}
		headless.chatTranslation = {}
		local stamps, callbacks, ids = {}, {}, 0
		-- Defaults for properties the instance model gives none. Reading one that was
		-- never set finds it here; a client's TextSource reads its server original.
		local defaults = {
			TextChatMessage = {
				Text = "",
				PrefixText = "",
				Translation = "",
				Metadata = "",
				MessageId = "",
				Status = Enum.TextChatMessageStatus.Unknown,
			},
			TextSource = { UserId = 0, CanSend = true },
			TextChatMessageProperties = { Text = "", PrefixText = "", Translation = "" },
		}
		local keys = {}
		for _, list in defaults do
			for k in list do
				keys[k] = true
			end
		end
		local previous = host.default
		function host.default(obj, k)
			local v = previous(obj, k)
			if v ~= nil or not keys[k] then
				return v
			end
			local list = defaults[obj.ClassName]
			if not list or list[k] == nil then
				return nil
			end
			if obj.ClassName == "TextSource" then
				local original = host.original and host.original(obj)
				if original then
					return original[k]
				end
			end
			local ok, stored = pcall(host.rawGet, obj, k)
			return if ok then stored else list[k]
		end
		-- The time a message was sent, which the instance model lacks.
		property("TextChatMessage", "Timestamp", function(m)
			return stamps[m] or env.DateTime.fromUnixTimestampMillis(0)
		end)
		host.setter("TextChatMessage", "Timestamp", function(m, v)
			if typeof(v) ~= "DateTime" then
				error(`Unable to assign property Timestamp. DateTime expected, got {typeof(v)}`, 3)
			end
			stamps[m] = v
		end)
		for class, names in {
			TextChatService = { "OnIncomingMessage", "OnChatWindowAdded", "OnBubbleAdded" },
			TextChannel = { "OnIncomingMessage", "ShouldDeliverCallback" },
		} do
			for _, name in names do
				property(class, name, function(o)
					return callbacks[o] and callbacks[o][name]
				end)
				host.setter(class, name, function(o, fn)
					if fn ~= nil and type(fn) ~= "function" then
						error(`Unable to assign property {name}. function expected, got {typeof(fn)}`, 3)
					end
					callbacks[o] = callbacks[o] or {}
					callbacks[o][name] = fn
				end)
			end
		end
		for class, names in {
			TextChatService = { "MessageReceived", "SendingMessage", "BubbleDisplayed" },
			TextChannel = { "MessageReceived" },
		} do
			for _, key in names do
				property(class, key, function(o)
					return host.event(o, key)
				end)
			end
		end
		local players = game:GetService("Players")
		local function disabled(userId)
			return headless.chatDisabled[userId] == true
		end
		-- The server Player whose client holds o, or nil for a server instance.
		local function clientPlayer(o)
			local root = o:FindFirstAncestorOfClass("DataModel")
			if root and root ~= game then
				return host.original(root:GetService("Players").LocalPlayer)
			end
			return nil
		end
		local function serverOnly(o, name)
			if clientPlayer(o) then
				error(name .. " can only be called from the server", 3)
			end
		end
		local fieldNames = { "Text", "PrefixText", "Translation", "Metadata", "MessageId", "Status" }
		local function message(data, channel, source)
			local m = Instance.new("TextChatMessage")
			for _, k in fieldNames do
				m[k] = data[k] or defaults.TextChatMessage[k]
			end
			stamps[m] = data.Timestamp
			m.TextChannel, m.TextSource = channel, source
			return m
		end
		local function dataOf(m)
			local data = { Timestamp = m.Timestamp }
			for _, k in fieldNames do
				data[k] = m[k]
			end
			return data
		end
		local function sourceOf(channel, userId)
			for _, child in channel:GetChildren() do
				if child:IsA("TextSource") and child.UserId == userId then
					return child
				end
			end
			return nil
		end
		-- The client's OnIncomingMessage callbacks run in its context, TextChatService's
		-- first. Properties set on a returned TextChatMessageProperties make a new message.
		local function incoming(player, service, channel, m)
			for _, o in { service, channel } do
				local fn = o and callbacks[o] and callbacks[o].OnIncomingMessage
				if fn then
					local result
					host.onClient(player, function()
						result = table.pack(fn(m))
					end)
					local props = result and result[1]
					if typeof(props) == "Instance" and props:IsA("TextChatMessageProperties") then
						local data = dataOf(m)
						for k in defaults.TextChatMessageProperties do
							local set, v = pcall(host.rawGet, props, k)
							if set then
								data[k] = v
							end
						end
						m = message(data, m.TextChannel, m.TextSource)
					end
				end
			end
			return m
		end
		-- A message about to show in a client's chat window, and as a bubble when its
		-- speaker has a character there, runs the display callbacks in that client's
		-- context. A configuration under TextChatService with Enabled off hides either.
		-- Nothing is drawn, so the properties a callback returns are not applied.
		-- DisplayBubble's message has an adornee and shows as a bubble only.
		local function display(player, service, m, adornee)
			local fns = service and callbacks[service]
			if not fns then
				return
			end
			local function shows(class)
				local config = service:FindFirstChildOfClass(class)
				return config == nil or config.Enabled
			end
			if not adornee and fns.OnChatWindowAdded and shows("ChatWindowConfiguration") then
				host.onClient(player, function()
					fns.OnChatWindowAdded(m)
				end)
			end
			local source = m.TextSource
			local speaker = source and service.Parent:GetService("Players"):GetPlayerByUserId(source.UserId)
			if fns.OnBubbleAdded and (adornee or speaker and speaker.Character) and shows("BubbleChatConfiguration") then
				host.onClient(player, function()
					fns.OnBubbleAdded(m, adornee)
				end)
			end
		end
		local function receive(player, service, channel, m)
			m = incoming(player, service, channel, m)
			display(player, service, m)
			if service then
				host.event(service, "MessageReceived"):fire(m)
			end
			host.event(channel, "MessageReceived"):fire(m)
			return m
		end
		-- Deliver a server channel's message to one player's active client.
		local function deliver(player, channel, source, data)
			local copy = host.clientCopy(player, channel)
			if not copy then
				return nil
			end
			local m = message(data, copy, source and host.clientCopy(player, source))
			return receive(player, copy:FindFirstAncestorOfClass("TextChatService"), copy, m)
		end
		local function nextId()
			ids += 1
			return string.format("00000000-0000-4000-8000-%012x", ids)
		end
		-- Commands under TextChatService trigger in every channel, those under a
		-- TextChannel only there. Aliases match case-insensitively by MatchMode, the
		-- primary alias first. A match sinks the message unless DeliverMessage is set.
		local function matches(lower, low, mode)
			local Mode = Enum.TextChatCommandMatchMode
			if mode == Mode.Exact then
				return #low >= 2 and lower == low
			elseif mode == Mode.WholeWord then
				local at = 1
				while #low >= 2 do
					local i, j = string.find(lower, low, at, true)
					if not i then
						break
					end
					local before, after = string.sub(lower, i - 1, i - 1), string.sub(lower, j + 1, j + 1)
					if (i == 1 or string.match(before, "%s")) and (after == "" or string.match(after, "[%s%p]")) then
						return true
					end
					at = i + 1
				end
				return false
			end
			local after = string.sub(lower, #low + 1, #low + 1)
			return #low > 0 and string.sub(lower, 1, #low) == low and (after == "" or after == " ")
		end
		-- The default commands' own behavior, set once the default channels exist.
		local onClientCommand, onServerCommand, muted = nil, nil, {}
		local function commands(channel, text)
			local service = channel:FindFirstAncestorOfClass("TextChatService")
			local found = {}
			local lower = string.lower(text)
			for _, cmd in if service then service:GetDescendants() else {} do
				if not cmd:IsA("TextChatCommand") or not cmd.Enabled then
					continue
				end
				local scope = cmd:FindFirstAncestorOfClass("TextChannel")
				if scope and scope ~= channel then
					continue
				end
				for _, alias in { cmd.PrimaryAlias, cmd.SecondaryAlias } do
					if matches(lower, string.lower(alias), cmd.MatchMode) then
						table.insert(found, { cmd = cmd, alias = alias })
						break
					end
				end
			end
			return found
		end
		local Status = Enum.TextChatMessageStatus
		method("TextChannel", "SendAsync", function(channel, text, metadata)
			if type(text) ~= "string" then
				error(`Unable to cast {typeof(text)} to string`, 2)
			end
			metadata = if metadata == nil then "" else tostring(metadata)
			local player = clientPlayer(channel)
			if not player then
				error("SendAsync can only be called from a client", 2)
			end
			local service = channel:FindFirstAncestorOfClass("TextChatService")
			local original = host.original(channel)
			local source = original and sourceOf(original, player.UserId)
			local mine = source and host.clientCopy(player, source)
			local data = {
				Text = text,
				Metadata = metadata,
				MessageId = nextId(),
				Timestamp = env.DateTime.now(),
				PrefixText = player.DisplayName,
				Status = Status.Sending,
			}
			local matched = if source and source.CanSend then commands(original, text) else {}
			-- A command that sinks the message triggers with its full text, and then only
			-- sinking commands trigger. Delivering commands trigger with their alias.
			local sinking = {}
			for _, m in matched do
				if not m.cmd.DeliverMessage then
					table.insert(sinking, m)
				end
			end
			local function trigger(list, onServer, full)
				for _, m in list do
					local arg = if full then text else m.alias
					if not onServer then
						local copy = host.clientCopy(player, m.cmd)
						if copy then
							host.event(copy, "Triggered"):fire(mine, arg)
						end
						onClientCommand(player, m.cmd, text)
					elseif source.Parent and m.cmd.Parent then
						host.event(m.cmd, "Triggered"):fire(source, arg)
						onServerCommand(player, m.cmd, text)
					end
				end
			end
			if #sinking > 0 then
				trigger(sinking, false, true)
				env.task.wait()
				trigger(sinking, true, true)
				data.Status = Status.Success
				return message(data, channel, mine)
			end
			trigger(matched, false, false)
			local sending = message(data, channel, mine)
			if service then
				host.event(service, "SendingMessage"):fire(sending)
			end
			display(player, service, incoming(player, service, channel, sending))
			env.task.wait()
			trigger(matched, true, false)
			local function fail(status)
				data.Status = status
				return message(data, channel, mine)
			end
			if not original or not original:IsDescendantOf(game) or player.Parent ~= players then
				return fail(Status.Unknown)
			elseif not source or source.Parent ~= original or not source.CanSend then
				return fail(Status.InvalidTextChannelPermissions)
			elseif disabled(player.UserId) then
				return fail(Status.InvalidPrivacySettings)
			elseif #metadata > 200 then
				data.Text, data.Metadata = "", ""
				return fail(Status.Unknown)
			end
			table.insert(headless.chatMessages, { channel = original, userId = player.UserId, text = text, metadata = metadata })
			host.event(player, "Chatted"):fire(text)
			data.Status = Status.Success
			local function as(to)
				local copy = table.clone(data)
				copy.Text = mask(text, player.UserId, to)
				return copy
			end
			local result = deliver(player, original, source, as(player.UserId))
			local requester = original.DirectChatRequester
			local check = callbacks[original] and callbacks[original].ShouldDeliverCallback
			local serverMessage = check and message(as(nil), original, source)
			for _, target in original:GetChildren() do
				local to = target:IsA("TextSource") and players:GetPlayerByUserId(target.UserId)
				if not to or to == player or disabled(to.UserId) or (muted[to] and muted[to][player.UserId]) then
					continue
				end
				if requester and disabled(requester.UserId) then
					continue
				end
				if check then
					local ok
					host.onServer(function()
						ok = check(serverMessage, target)
					end)
					if not ok then
						continue
					end
				end
				deliver(to, original, source, as(to.UserId))
			end
			return result or message(data, channel, mine)
		end)
		method("TextChannel", "DisplaySystemMessage", function(channel, text, metadata)
			if type(text) ~= "string" then
				error(`Unable to cast {typeof(text)} to string`, 2)
			end
			local player = clientPlayer(channel)
			if not player then
				error("DisplaySystemMessage can only be called from a client", 2)
			end
			local m = message({
				Text = text,
				Metadata = if metadata == nil then "" else tostring(metadata),
				MessageId = nextId(),
				Timestamp = env.DateTime.now(),
				Status = Status.Success,
			}, channel, nil)
			return receive(player, channel:FindFirstAncestorOfClass("TextChatService"), channel, m)
		end)
		local function addSource(channel, player)
			local found = sourceOf(channel, player.UserId)
			if found then
				return found, false
			end
			local source = Instance.new("TextSource")
			source.Name = player.DisplayName
			source.UserId = player.UserId
			source.Parent = channel
			return source, true
		end
		method("TextChannel", "AddUserAsync", function(channel, userId)
			userId = host.userIdOf(userId)
			serverOnly(channel, "AddUserAsync")
			env.task.wait()
			local player = players:GetPlayerByUserId(userId)
			if not player or disabled(userId) then
				return nil, false
			end
			return addSource(channel, player)
		end)
		method("TextChannel", "SetDirectChatRequester", function(channel, requester)
			serverOnly(channel, "SetDirectChatRequester")
			if typeof(requester) ~= "Instance" or not requester:IsA("Player") then
				error("SetDirectChatRequester expects a Player", 2)
			end
			channel.DirectChatRequester = requester
			if not channel:FindFirstChildWhichIsA("TextSource") then
				addSource(channel, requester)
			end
		end)
		local function present(userId)
			if not players:GetPlayerByUserId(userId) then
				error("User " .. tostring(userId) .. " is not in this server", 3)
			end
		end
		method("TextChatService", "CanUserChatAsync", function(service, userId)
			userId = host.userIdOf(userId)
			local player = clientPlayer(service)
			if player and player.UserId ~= userId then
				error("CanUserChatAsync can only check the local user on a client", 2)
			end
			present(userId)
			env.task.wait()
			return not disabled(userId)
		end)
		method("TextChatService", "CanUsersChatAsync", function(service, from, to)
			from = host.userIdOf(from)
			to = host.userIdOf(to)
			serverOnly(service, "CanUsersChatAsync")
			present(from)
			present(to)
			env.task.wait()
			return not disabled(from) and not disabled(to)
		end)
		do
			-- The place's chat style is headless.chatStyle, Classic by default as in a new
			-- place. BubbleChat and ClassicChat follow it until a script sets them. Each
			-- user's own translation setting is headless.chatTranslation[userId], on by
			-- default; the server has no user of its own and reads false.
			local previous = host.default
			function host.default(obj, k)
				local players = (k == "BubbleChat" or k == "ClassicChat") and obj.ClassName == "Players"
				if players or (k == "ChatTranslationEnabled" and obj.ClassName == "TextChatService") then
					local ok, v = pcall(host.rawGet, obj, k)
					if ok then
						return v
					elseif not players then
						local player = clientPlayer(obj)
						return player ~= nil and headless.chatTranslation[player.UserId] ~= false
					end
					local style = headless.chatStyle or Enum.ChatStyle.Classic
					if type(style) == "string" then
						style = Enum.ChatStyle[style]
					end
					return style == Enum.ChatStyle.ClassicAndBubble
						or style == (if k == "BubbleChat" then Enum.ChatStyle.Bubble else Enum.ChatStyle.Classic)
				end
				return previous(obj, k)
			end
			-- Each player's chat group IDs, from headless.chatGroups[userId]. Without a
			-- fixture every user whose chat is on shares the group "default".
			method("TextChatService", "GetChatGroupsAsync", function(service, list)
				serverOnly(service, "GetChatGroupsAsync")
				if type(list) ~= "table" then
					error(`Unable to cast {typeof(list)} to Instances`, 2)
				end
				local ids = {}
				for i, p in list do
					if typeof(p) ~= "Instance" or not p:IsA("Player") then
						error("GetChatGroupsAsync expects an array of Players", 2)
					end
					present(p.UserId)
					ids[i] = p.UserId
				end
				env.task.wait()
				local out = {}
				for i, id in ids do
					local groups = headless.chatGroups[id]
					if groups == nil then
						groups = if disabled(id) then {} else { "default" }
					end
					groups = table.clone(groups)
					table.sort(groups)
					out[i] = groups
				end
				return out
			end)
		end
		method("TextChatService", "CanUsersDirectChatAsync", function(service, requester, userIds)
			requester = host.userIdOf(requester)
			if type(userIds) == "table" then
				userIds = table.clone(userIds)
				for i, v in userIds do
					userIds[i] = host.userIdOf(v)
				end
			end
			serverOnly(service, "CanUsersDirectChatAsync")
			present(requester)
			env.task.wait()
			local list = {}
			if not disabled(requester) then
				for _, id in userIds do
					if id ~= requester and players:GetPlayerByUserId(id) and not disabled(id) then
						table.insert(list, id)
					end
				end
			end
			return list
		end)
		method("TextChatService", "DisplayBubble", function(service, partOrCharacter, text)
			if not clientPlayer(service) then
				error("DisplayBubble can only be called from a client", 2)
			end
			local m = message({
				Text = tostring(text),
				MessageId = nextId(),
				Timestamp = env.DateTime.now(),
				Status = Status.Success,
			}, nil, nil)
			display(clientPlayer(service), service, m, partOrCharacter)
			host.event(service, "BubbleDisplayed"):fire(partOrCharacter, m)
		end)
		-- Default channels exist from the start. Every player gets a TextSource in
		-- RBXGeneral, removed with all of theirs when they leave.
		local chat = game:GetService("TextChatService")
		if chat.CreateDefaultTextChannels and not chat:FindFirstChild("TextChannels") then
			local folder = Instance.new("Folder")
			folder.Name = "TextChannels"
			for _, name in { "RBXGeneral", "RBXSystem" } do
				local channel = Instance.new("TextChannel")
				channel.Name = name
				channel.Parent = folder
			end
			folder.Parent = chat
		end
		local function joined(player)
			local general = chat:FindFirstChild("TextChannels") and chat.TextChannels:FindFirstChild("RBXGeneral")
			if general and general:IsA("TextChannel") then
				addSource(general, player)
			end
		end
		-- Team channels follow the team colors in use, with a TextSource for every
		-- non-neutral player of that color. They update a moment after a change.
		local function syncTeamChannels()
			local folder = chat:FindFirstChild("TextChannels")
			if not chat.CreateDefaultTextChannels or not folder then
				return
			end
			local teams = game:FindService("Teams")
			local colors = {}
			for _, t in if teams then teams:GetChildren() else {} do
				if t:IsA("Team") then
					colors["RBXTeam" .. t.TeamColor.Name] = t.TeamColor
				end
			end
			for _, channel in folder:GetChildren() do
				if channel:IsA("TextChannel") and string.sub(channel.Name, 1, 7) == "RBXTeam" and not colors[channel.Name] then
					channel:Destroy()
				end
			end
			for name, color in colors do
				local channel = folder:FindFirstChild(name)
				if not channel then
					channel = Instance.new("TextChannel")
					channel.Name = name
					channel.Parent = folder
				end
				for _, p in players:GetPlayers() do
					local member = not p.Neutral and p.TeamColor == color
					local found = sourceOf(channel, p.UserId)
					if member and not found then
						addSource(channel, p)
					elseif found and not member then
						found:Destroy()
					end
				end
			end
		end
		local queued = false
		local function queueTeamChannels()
			if not queued then
				queued = true
				env.task.defer(function()
					queued = false
					syncTeamChannels()
				end)
			end
		end
		for _, key in { "Team", "Neutral", "TeamColor", "Parent" } do
			local previous = host.afterWrite[key]
			host.afterWrite[key] = function(o, ...)
				if previous then
					previous(o, ...)
				end
				local class = o.ClassName
				if (class == "Team" or (class == "Player" and key ~= "Parent")) and not host.original(o) then
					queueTeamChannels()
				end
			end
		end
		syncTeamChannels()

		-- Default commands. /team and /whisper move the chat bar to the team or whisper
		-- channel, kept here and in the client's ChatInputBarConfiguration when it has
		-- one. /mute and /unmute stop or restart delivery from a user to this client.
		-- The others only sink the message: they act on the chat window.
		local builtin, targets = {}, {}
		if chat.CreateDefaultCommands and not chat:FindFirstChild("TextChatCommands") then
			local folder = Instance.new("Folder")
			folder.Name = "TextChatCommands"
			for _, spec in {
				{ "RBXClearCommand", "/clear", "/cls" },
				{ "RBXConsoleCommand", "/console", "" },
				{ "RBXEmoteCommand", "/emote", "/e" },
				{ "RBXHelpCommand", "/help", "/?" },
				{ "RBXMuteCommand", "/mute", "/m", "mute" },
				{ "RBXTeamCommand", "/team", "/t", "team" },
				{ "RBXUnmuteCommand", "/unmute", "/um", "unmute" },
				{ "RBXVersionCommand", "/version", "/v" },
				{ "RBXWhisperCommand", "/whisper", "/w", "whisper" },
			} do
				local cmd = Instance.new("TextChatCommand")
				cmd.Name, cmd.PrimaryAlias, cmd.SecondaryAlias = spec[1], spec[2], spec[3]
				cmd.Parent = folder
				builtin[cmd] = spec[4]
			end
			folder.Parent = chat
		end
		local function argument(text)
			return string.match(text, "^%S+%s+(.-)%s*$") or ""
		end
		-- "@Name" names a user by Name; anything else by DisplayName, then Name.
		local function named(text, except)
			local lower = string.lower(text)
			local byName = string.sub(lower, 1, 1) == "@"
			for _, pass in { "DisplayName", "Name" } do
				for _, p in players:GetPlayers() do
					local key = if byName then "Name" else pass
					local want = if byName then string.sub(lower, 2) else lower
					if p ~= except and string.lower(p[key]) == want then
						return p
					end
				end
			end
			return nil
		end
		local function setTarget(player, channel)
			targets[player] = channel
			local copy = host.clientCopy(player, channel)
			local service = copy and copy:FindFirstAncestorOfClass("TextChatService")
			local bar = service and service:FindFirstChildOfClass("ChatInputBarConfiguration")
			if bar then
				bar.TargetTextChannel = copy
			end
		end
		function onClientCommand(player, cmd, text)
			local kind = builtin[cmd]
			if kind == "team" then
				local folder = chat:FindFirstChild("TextChannels")
				local team = not player.Neutral and folder and folder:FindFirstChild("RBXTeam" .. player.TeamColor.Name)
				if team and sourceOf(team, player.UserId) then
					setTarget(player, team)
				end
			elseif kind == "mute" or kind == "unmute" then
				local who = named(argument(text), player)
				if who then
					muted[player] = muted[player] or {}
					muted[player][who.UserId] = if kind == "mute" then true else nil
				end
			end
		end
		function onServerCommand(player, cmd, text)
			local folder = chat:FindFirstChild("TextChannels")
			local who = builtin[cmd] == "whisper" and folder and named(argument(text), player)
			if not who then
				return
			end
			local name = `RBXWhisper:{math.min(player.UserId, who.UserId)}_{math.max(player.UserId, who.UserId)}`
			local channel = folder:FindFirstChild(name)
			if not channel then
				channel = Instance.new("TextChannel")
				channel.Name = name
				channel.Parent = folder
			end
			addSource(channel, player)
			addSource(channel, who)
			setTarget(player, channel)
		end

		for _, player in players:GetPlayers() do
			joined(player)
		end
		players.PlayerAdded:Connect(function(player)
			joined(player)
			queueTeamChannels()
		end)
		players.PlayerRemoving:Connect(function(player)
			local folder = chat:FindFirstChild("TextChannels")
			for _, o in if folder then folder:GetChildren() else {} do
				local a, b = string.match(o.Name, "^RBXWhisper:(%d+)_(%d+)$")
				if o:IsA("TextChannel") and (tonumber(a) == player.UserId or tonumber(b) == player.UserId) then
					o:Destroy()
				end
			end
			for _, o in chat:GetDescendants() do
				if o:IsA("TextSource") and o.UserId == player.UserId then
					o:Destroy()
				end
			end
			muted[player], targets[player] = nil, nil
		end)
		do
			-- The default chat input bar takes focus on a client from / or its
			-- KeyboardKeyCode, while Enabled and no TextBox has focus; keys typed while it
			-- has focus reach UserInputService as processed, and Return or Escape release
			-- it. IsFocused follows, with change signals. Typed keys build no message:
			-- headless.chat sends text as typed.
			local barFocus = {}
			local function setFocused(bar, on)
				local ok, was = pcall(host.rawGet, bar, "IsFocused")
				if (ok and was == true) ~= on then
					host.rawSet(bar, "IsFocused", on)
					host.event(bar, "IsFocused"):fire()
					host.event(bar, "Changed"):fire("IsFocused")
				end
			end
			function host.chatBarKey(world, input, key, down)
				local bar = world:GetService("TextChatService"):FindFirstChildOfClass("ChatInputBarConfiguration")
				local held = barFocus[input]
				if held and (held ~= bar or not held.Enabled) then
					barFocus[input] = nil
					setFocused(held, false)
					held = nil
				end
				if held then
					if down and (key == Enum.KeyCode.Return or key == Enum.KeyCode.Escape) then
						barFocus[input] = nil
						setFocused(held, false)
					end
					return true
				end
				if down and bar and bar.Enabled and (key == Enum.KeyCode.Slash or key == bar.KeyboardKeyCode) then
					barFocus[input] = bar
					setFocused(bar, true)
					return true
				end
				return false
			end
			host.derive("ChatInputBarConfiguration", {
				IsFocused = {
					function(bar)
						local ok, v = pcall(host.rawGet, bar, "IsFocused")
						return ok and v == true
					end,
				},
			})
			-- New message properties take the window's text settings, as in Studio.
			method("ChatWindowConfiguration", "DeriveNewMessageProperties", function(config)
				local props = Instance.new("ChatWindowMessageProperties")
				props.PrefixText, props.Text, props.Translation = "", "", ""
				props.FontFace, props.TextColor3, props.TextSize = config.FontFace, config.TextColor3, config.TextSize
				props.TextStrokeColor3, props.TextStrokeTransparency = config.TextStrokeColor3, config.TextStrokeTransparency
				return props
			end)
		end
		-- Send text from a player's client as if typed into the chat bar: to the
		-- channel given, else the chat bar's target channel, else RBXGeneral.
		function headless.chat(player, text, channel)
			local service = headless.clientGame(player):GetService("TextChatService")
			local bar = service:FindFirstChildOfClass("ChatInputBarConfiguration")
			local target = targets[player]
			if bar then
				target = bar.TargetTextChannel and host.original(bar.TargetTextChannel)
			end
			if target and not target:IsDescendantOf(chat) then
				target = nil
			end
			channel = channel
				or target
				or (chat:FindFirstChild("TextChannels") and chat.TextChannels:FindFirstChild("RBXGeneral"))
			assert(channel, "No channel given and no RBXGeneral channel")
			local copy = assert(host.clientCopy(player, channel), "The channel is not replicated to this client")
			return copy:SendAsync(text)
		end

		-- Legacy chat. Chat:Chat fires Chatted where it is called; from the server the
		-- event also reaches each active client a moment later, with that client's copy
		-- of the part. Each side keeps its own chat callbacks. SetBubbleChatSettings
		-- stores the settings it was given in headless.bubbleChatSettings[userId].
		headless.bubbleChatSettings = {}
		local chatCallbacks = {}
		property("Chat", "Chatted", function(o)
			return host.event(o, "Chatted")
		end)
		local function enumArg(enum, v, n, name)
			if typeof(v) == "EnumItem" and v.EnumType == enum then
				return v
			end
			for _, item in enum:GetEnumItems() do
				if v == item.Name or v == item.Value then
					return item
				end
			end
			error(`Unable to cast {typeof(v)} to {tostring(enum)} for argument {n} of {name}`, 3)
		end
		method("Chat", "Chat", function(service, part, text, color)
			if part ~= nil and typeof(part) ~= "Instance" then
				error(`Unable to cast {typeof(part)} to Instance`, 2)
			end
			if type(text) == "number" then
				text = tostring(text)
			elseif type(text) ~= "string" then
				error(`Unable to cast {typeof(text)} to string`, 2)
			end
			color = if color == nil then Enum.ChatColor.Blue else enumArg(Enum.ChatColor, color, 3, "Chat")
			host.event(service, "Chatted"):fire(part, text, color)
			if clientPlayer(service) then
				return
			end
			env.task.defer(function()
				for _, ws in host.replicas(game:GetService("Workspace")) do
					local copy = ws.Parent
					local player = host.original(copy:GetService("Players").LocalPlayer)
					if player and player.Parent == players then
						local target = part and host.clientCopy(player, part)
						host.event(copy:GetService("Chat"), "Chatted"):fire(target, text, color)
					end
				end
			end)
		end)
		local serverCallback = { OnServerReceivingMessage = true }
		method("Chat", "RegisterChatCallback", function(service, kind, fn)
			kind = enumArg(Enum.ChatCallbackType, kind, 1, "RegisterChatCallback")
			if type(fn) ~= "function" then
				error(`Unable to cast {typeof(fn)} to function`, 2)
			end
			local onClient = clientPlayer(service) ~= nil
			if serverCallback[kind.Name] and onClient then
				error(kind.Name .. " can only be registered on the server", 2)
			elseif not serverCallback[kind.Name] and not onClient then
				error(kind.Name .. " can only be registered on a client", 2)
			end
			chatCallbacks[service] = chatCallbacks[service] or {}
			chatCallbacks[service][kind] = fn
		end)
		method("Chat", "InvokeChatCallback", function(service, kind, ...)
			kind = enumArg(Enum.ChatCallbackType, kind, 1, "InvokeChatCallback")
			local fn = chatCallbacks[service] and chatCallbacks[service][kind]
			if not fn then
				error("No callback registered for " .. kind.Name, 2)
			end
			return fn(...)
		end)
		method("Chat", "CanUserChatAsync", function(service, userId)
			userId = host.userIdOf(userId)
			local player = clientPlayer(service)
			if player and player.UserId ~= userId then
				error("CanUserChatAsync can only check the local user on a client", 2)
			end
			present(userId)
			env.task.wait()
			return not disabled(userId)
		end)
		method("Chat", "CanUsersChatAsync", function(service, from, to)
			from = host.userIdOf(from)
			to = host.userIdOf(to)
			serverOnly(service, "CanUsersChatAsync")
			present(from)
			present(to)
			env.task.wait()
			return not disabled(from) and not disabled(to)
		end)
		method("Chat", "SetBubbleChatSettings", function(service, settings)
			local player = clientPlayer(service)
			if not player then
				error("SetBubbleChatSettings can only be called from a client", 2)
			elseif type(settings) ~= "table" then
				error(`Unable to cast {typeof(settings)} to table`, 2)
			end
			headless.bubbleChatSettings[player.UserId] = table.clone(settings)
		end)
	end
	-- Localization tables keep their entries in Contents, the JSON form Roblox
	-- saves, so places, clones and the instance model carry them. Translators from
	-- LocalizationService search the server's LocalizationService tables, which
	-- replicate in Roblox, then the cloud table that headless.translations stands
	-- in for: a list of entries in GetEntries form.
	do
		headless.countryRegions = {}
		local function entries(t)
			local ok, list = pcall(host.decode, t.Contents)
			return if ok and type(list) == "table" then list else {}
		end
		local function store(t, list)
			t.Contents = if #list == 0 then "[]" else host.encode(list)
		end
		local function text(v, name, n)
			if type(v) ~= "string" then
				error(`Unable to cast {typeof(v)} to string for {name}`, n or 3)
			end
			return v
		end
		local function public(e)
			local values = {}
			for locale, s in e.values or {} do
				values[locale] = s
			end
			return {
				Key = e.key or "",
				Source = e.source or "",
				Context = e.context or "",
				Example = e.examples or "",
				Values = values,
			}
		end
		-- A non-empty key identifies an entry alone; otherwise source and context do.
		local function find(list, key, source, context)
			for i, e in list do
				if key ~= "" then
					if e.key == key then
						return e, i
					end
				elseif (e.key or "") == "" and e.source == source and (e.context or "") == context then
					return e, i
				end
			end
			return nil
		end
		local function edit(t, key, source, context, create, fn)
			text(key, "key", 4)
			text(source, "source", 4)
			text(context, "context", 4)
			local list = entries(t)
			local e = find(list, key, source, context)
			if not e and create then
				if key == "" and source == "" then
					error("An entry needs a key or a source", 3)
				end
				e = { key = key, source = source, context = context, examples = "", values = {} }
				table.insert(list, e)
			end
			if e then
				e.values = e.values or {}
				fn(e, list)
				store(t, list)
			end
		end
		method("LocalizationTable", "GetEntries", function(t)
			local out = {}
			for i, e in entries(t) do
				out[i] = public(e)
			end
			return out
		end)
		method("LocalizationTable", "SetEntries", function(t, list)
			if type(list) ~= "table" then
				error("SetEntries expects an array of entries", 2)
			end
			local saved, keys = {}, {}
			for i, e in list do
				if type(e) ~= "table" then
					error(`Entry {i} is not a table`, 2)
				end
				local values = {}
				for locale, s in e.Values or {} do
					values[string.lower(text(locale, "locale", 2))] = text(s, "value", 2)
				end
				local key = text(e.Key or "", "Key", 2)
				if key ~= "" then
					if keys[key] then
						error(`Duplicate key {key}`, 2)
					end
					keys[key] = true
				end
				saved[i] = {
					key = key,
					source = text(e.Source or "", "Source", 2),
					context = text(e.Context or "", "Context", 2),
					examples = text(e.Example or "", "Example", 2),
					values = values,
				}
			end
			store(t, saved)
		end)
		method("LocalizationTable", "SetEntryValue", function(t, key, source, context, locale, value)
			locale, value = string.lower(text(locale, "localeId")), text(value, "text")
			edit(t, key, source, context, true, function(e)
				e.values[locale] = if value == "" then nil else value
			end)
		end)
		method("LocalizationTable", "RemoveEntryValue", function(t, key, source, context, locale)
			locale = string.lower(text(locale, "localeId"))
			edit(t, key, source, context, false, function(e)
				e.values[locale] = nil
			end)
		end)
		method("LocalizationTable", "RemoveEntry", function(t, key, source, context)
			edit(t, key, source, context, false, function(e, list)
				table.remove(list, table.find(list, e))
			end)
		end)
		method("LocalizationTable", "RemoveTargetLocale", function(t, locale)
			locale = string.lower(text(locale, "localeId"))
			local list = entries(t)
			for _, e in list do
				if e.values then
					e.values[locale] = nil
				end
			end
			store(t, list)
		end)
		method("LocalizationTable", "SetEntryKey", function(t, key, source, context, newKey)
			text(newKey, "newKey")
			edit(t, key, source, context, true, function(e, list)
				if newKey ~= "" and newKey ~= e.key and find(list, newKey, "", "") then
					error(`Key {newKey} is already in use`, 4)
				end
				e.key = newKey
			end)
		end)
		for name, field in { SetEntrySource = "source", SetEntryContext = "context", SetEntryExample = "examples" } do
			method("LocalizationTable", name, function(t, key, source, context, value)
				text(value, "value")
				edit(t, key, source, context, true, function(e)
					e[field] = value
				end)
			end)
		end
		-- The tables a translator searches, in order, as lists of raw entries.
		local searches = {}
		local function translator(locale, search)
			local tr = Instance.new("Translator")
			tr.LocaleId = locale
			searches[tr] = search
			return tr
		end
		-- Entries in the order automatic localization searches tables: the nearest
		-- GuiBase2d's RootLocalizationTable with its LocalizationTable ancestors, then
		-- each table under LocalizationService from its deepest descendants up, then
		-- the cloud table. Entries within a table keep their stored order.
		method("LocalizationService", "GetTableEntries", function(service, instance)
			if instance ~= nil and typeof(instance) ~= "Instance" then
				error(`Unable to cast {typeof(instance)} to Instance`, 2)
			end
			local order = {}
			local at = instance
			while at do
				local root = at:IsA("GuiBase2d") and at.RootLocalizationTable
				if root then
					while root and root:IsA("LocalizationTable") do
						table.insert(order, root)
						root = root.Parent
					end
					break
				end
				at = at.Parent
			end
			for _, child in service:GetChildren() do
				if child:IsA("LocalizationTable") then
					local nested, depth = {}, {}
					for i, d in child:GetDescendants() do
						if d:IsA("LocalizationTable") then
							local n, p = 0, d
							while p ~= child do
								n, p = n + 1, p.Parent
							end
							depth[d] = n * 1e6 - i
							table.insert(nested, d)
						end
					end
					table.sort(nested, function(a, b)
						return depth[a] > depth[b]
					end)
					table.move(nested, 1, #nested, #order + 1, order)
					table.insert(order, child)
				end
			end
			local out = {}
			for _, t in order do
				local list = {}
				for _, e in entries(t) do
					table.insert(list, public(e))
				end
				table.insert(out, list)
			end
			if headless.translations then
				local cloud = {}
				for _, e in headless.translations do
					local values = {}
					for locale, s in e.Values or {} do
						values[locale] = s
					end
					table.insert(cloud, {
						Key = e.Key or "",
						Source = e.Source or "",
						Context = e.Context or "",
						Example = e.Example or "",
						Values = values,
					})
				end
				table.insert(out, cloud)
			end
			return out
		end)
		-- Core scripts do not run offline. headless.corescriptTables lists entry lists in
		-- GetEntries form, returned as LocalizationTables that each call shares.
		local core = setmetatable({}, { __mode = "k" })
		method("LocalizationService", "GetCorescriptLocalizations", function()
			local fixture = headless.corescriptTables or {}
			local made = core[fixture]
			if not made then
				made = {}
				for i, list in fixture do
					local t = Instance.new("LocalizationTable")
					t.Name = "CoreScriptLocalization" .. i
					t:SetEntries(list)
					table.insert(made, t)
				end
				core[fixture] = made
			end
			return table.clone(made)
		end)
		local function serviceTables()
			local lists = {}
			for _, o in game:GetService("LocalizationService"):GetDescendants() do
				if o:IsA("LocalizationTable") then
					table.insert(lists, entries(o))
				end
			end
			local cloud = {}
			for i, e in headless.translations or {} do
				local values = {}
				for locale, s in e.Values or {} do
					values[string.lower(locale)] = s
				end
				cloud[i] = { key = e.Key or "", source = e.Source or "", context = e.Context or "", values = values }
			end
			table.insert(lists, cloud)
			return lists
		end
		method("LocalizationTable", "GetTranslator", function(t, locale)
			locale = string.lower(text(locale, "localeId"))
			return translator(locale, function()
				local lists, at = {}, t
				while at do
					if at:IsA("LocalizationTable") then
						table.insert(lists, entries(at))
					end
					at = at.Parent
				end
				return lists
			end)
		end)
		-- A translation for "es-es" is looked up under "es-es", then under "es".
		local function valueFor(e, locale)
			local values = e.values or {}
			return values[locale] or values[string.match(locale, "^([^-]+)")] or e.source or ""
		end
		local function lower(s)
			return string.lower(s)
		end
		-- Contexts are compared one name at a time from the right, ignoring case;
		-- the entry sharing the most names wins, and an entry without a context
		-- wins a tie.
		local function translate(tr, context, source)
			local path = if typeof(context) == "Instance" then string.split(lower(context:GetFullName()), ".") else {}
			local best, score
			for _, list in searches[tr]() do
				for _, e in list do
					if e.source ~= source then
						continue
					end
					local s = 0
					if (e.context or "") ~= "" then
						local parts = string.split(lower(e.context), ".")
						while s < #parts and s < #path and parts[#parts - s] == path[#path - s] do
							s += 1
						end
						s -= 0.5
					end
					if not best or s > score then
						best, score = e, s
					end
				end
			end
			return if best then valueFor(best, tr.LocaleId) else source
		end
		method("Translator", "Translate", function(tr, context, source)
			return translate(tr, context, text(source, "text"))
		end)
		local function grouped(n)
			local s = string.format("%.2f", math.abs(n))
			local whole, frac = string.match(s, "^(%d+)(%.%d+)$")
			whole = string.reverse((string.gsub(string.reverse(whole), "(%d%d%d)", "%1,")))
			whole = string.gsub(whole, "^,", "")
			return (if n < 0 then "-" else "") .. whole .. frac
		end
		local function hex(n)
			n = math.floor(n)
			local lo, hi = n % 2 ^ 32, math.floor(n / 2 ^ 32) % 2 ^ 32
			return if hi ~= 0 then string.format("%X%08X", hi, lo) else string.format("%X", lo)
		end
		local function clock(t)
			local h = tonumber(os.date("!%H", t))
			return string.format("%d:%s %s", (h - 1) % 12 + 1, os.date("!%M", t), if h < 12 then "AM" else "PM")
		end
		local function day(t)
			return string.format("%d/%d/%s", tonumber(os.date("!%m", t)), tonumber(os.date("!%d", t)), os.date("!%Y", t))
		end
		-- Format specifiers use en-us conventions for every locale.
		local formats = {
			int = function(v)
				return string.format("%d", if v < 0 then -math.floor(-v + 0.5) else math.floor(v + 0.5))
			end,
			fixed = function(v)
				return string.format("%.2f", v)
			end,
			num = grouped,
			HEX = hex,
			hex = function(v)
				return string.lower(hex(v))
			end,
			datetime = function(v)
				return os.date("!%Y-%m-%d %H:%M:%S", math.floor(v))
			end,
			iso8601 = function(v)
				return os.date("!%Y-%m-%dT%H:%M:%SZ", math.floor(v))
			end,
			shorttime = function(v)
				return clock(math.floor(v))
			end,
			shortdatetime = function(v)
				return day(math.floor(v)) .. " " .. clock(math.floor(v))
			end,
			shortdate = function(v)
				return day(math.floor(v))
			end,
		}
		method("Translator", "FormatByKey", function(tr, key, args)
			text(key, "key")
			local entry
			for _, list in searches[tr]() do
				for _, e in list do
					if e.key == key then
						entry = e
						break
					end
				end
				if entry then
					break
				end
			end
			if not entry then
				error(`FormatByKey: no entry has the key {key}`, 2)
			end
			args = args or {}
			local result = string.gsub(valueFor(entry, tr.LocaleId), "{([%w_]+):?([%w]*)}", function(name, spec)
				local value = args[tonumber(name) or name]
				if value == nil then
					error(`FormatByKey: no value for parameter {name}`, 4)
				end
				if spec == "" then
					return tostring(value)
				elseif spec == "translate" then
					return translate(tr, game, tostring(value))
				end
				local format = formats[spec]
				if not format then
					error(`FormatByKey: unknown format {spec}`, 4)
				elseif type(value) ~= "number" then
					error(`FormatByKey: parameter {name} must be a number for {spec}`, 4)
				end
				return format(value)
			end)
			return result
		end)
		-- A player's translator follows the player's LocaleId.
		local following = {}
		local afterLocale = host.afterWrite.LocaleId
		host.afterWrite.LocaleId = function(o, v, ...)
			if afterLocale then
				afterLocale(o, v, ...)
			end
			for _, tr in following[o] or {} do
				tr.LocaleId = string.lower(v)
			end
		end
		method("LocalizationService", "GetTranslatorForPlayerAsync", function(_, player)
			if typeof(player) ~= "Instance" or not player:IsA("Player") then
				error("GetTranslatorForPlayerAsync expects a Player", 2)
			end
			env.task.wait()
			local tr = translator(string.lower(player.LocaleId), serviceTables)
			following[player] = following[player] or {}
			table.insert(following[player], tr)
			return tr
		end)
		-- Automatic localization of GUI text, in the player's locale, searching the
		-- nearest RootLocalizationTable and its LocalizationTable ancestors first.
		function host.autoLocalize(obj, player, source)
			local tr = translator(string.lower(player.LocaleId), function()
				local lists, at = {}, obj
				while at do
					local root = at:IsA("GuiBase2d") and at.RootLocalizationTable
					if root then
						while root and root:IsA("LocalizationTable") do
							table.insert(lists, entries(root))
							root = root.Parent
						end
						break
					end
					at = at.Parent
				end
				for _, list in serviceTables() do
					table.insert(lists, list)
				end
				return lists
			end)
			local out = translate(tr, obj, source)
			tr:Destroy()
			return out
		end
		method("LocalizationService", "GetTranslatorForLocaleAsync", function(_, locale)
			text(locale, "locale")
			if not string.match(locale, "^%a%a%a?$") and not string.match(locale, "^%a%a%a?%-%w+$") then
				error(`{locale} is not a valid locale`, 2)
			end
			env.task.wait()
			return translator(string.lower(locale), serviceTables)
		end)
		method("LocalizationService", "GetCountryRegionForPlayerAsync", function(_, player)
			if typeof(player) ~= "Instance" or not player:IsA("Player") then
				error("GetCountryRegionForPlayerAsync expects a Player", 2)
			end
			env.task.wait()
			return headless.countryRegions[player.UserId] or "US"
		end)
	end
	-- Badges come from headless.badges, badge info keyed by badge ID. Ownership is
	-- headless.ownedBadges[userId][badgeId], true (owned since the session began)
	-- or the award time in Unix seconds.
	-- Awards are server only and are appended to headless.badgeAwards.
	headless.ownedBadges = {}
	headless.badgeAwards = {}
	local awardCounts, started = {}, env.os.time()
	local function clientRoot(service)
		return if service.Parent ~= game then service.Parent else nil
	end
	local function badge(id)
		local info = (headless.badges or {})[id]
		if not info then
			host.limit("missingBadge")
			error("Missing badge fixture " .. tostring(id), 3)
		end
		return info
	end
	local function owned(userId, id)
		local list = headless.ownedBadges[userId]
		return list and list[id]
	end
	local function localOnly(service, userId)
		local root = clientRoot(service)
		if root and root:GetService("Players").LocalPlayer.UserId ~= userId then
			error("A client can only check badges of its local user", 3)
		end
	end
	method("BadgeService", "GetBadgeInfoAsync", function(_, id)
		local info = badge(id)
		env.task.wait()
		return {
			Name = info.Name or "",
			Description = info.Description or "",
			IconImageId = info.IconImageId or 0,
			IsEnabled = info.IsEnabled ~= false,
			AwardCount = (info.AwardCount or 0) + (awardCounts[id] or 0),
			PastDayAwardCount = (info.PastDayAwardCount or 0) + (awardCounts[id] or 0),
			Rarity = info.Rarity or 0,
		}
	end)
	method("BadgeService", "AwardBadgeAsync", function(service, userId, id)
		userId = host.userIdOf(userId)
		if clientRoot(service) then
			error("AwardBadgeAsync can only be called from a server script", 2)
		end
		local info = badge(id)
		env.task.wait()
		local ok = info.IsEnabled ~= false
			and game:GetService("Players"):GetPlayerByUserId(userId) ~= nil
			and not owned(userId, id)
		if ok then
			headless.ownedBadges[userId] = headless.ownedBadges[userId] or {}
			headless.ownedBadges[userId][id] = env.os.time()
			awardCounts[id] = (awardCounts[id] or 0) + 1
		end
		table.insert(headless.badgeAwards, { userId = userId, badgeId = id, awarded = ok })
		return ok
	end)
	method("BadgeService", "UserHasBadgeAsync", function(service, userId, id)
		userId = host.userIdOf(userId)
		localOnly(service, userId)
		env.task.wait()
		return owned(userId, id) ~= nil and owned(userId, id) ~= false
	end)
	-- AwardedDate is a table with UnixTimestamp and UnixTimestampMillis; the simulator has no DateTime.
	method("BadgeService", "GetUserBadgesAsync", function(service, userId, ids)
		userId = host.userIdOf(userId)
		localOnly(service, userId)
		assert(type(ids) == "table" and #ids <= 100, "GetUserBadgesAsync accepts at most 100 badge IDs")
		env.task.wait()
		local list = {}
		for _, id in ids do
			local when = owned(userId, id)
			if when then
				local seconds = if type(when) == "number" then when else started
				table.insert(list, {
					BadgeId = id,
					AwardedDate = { UnixTimestamp = seconds, UnixTimestampMillis = seconds * 1000 },
				})
			end
		end
		return list
	end)
	method("TeleportService", "SetTeleportGui", function(s, gui)
		ui[s] = gui
	end)
	-- Teleports never leave the worker. Each player's teleport is appended to
	-- headless.teleports and decided by headless.teleport: nil or true succeeds, false
	-- or an Enum.TeleportResult fails, and a function(player, placeId, options) returns
	-- one of those and an optional message. A teleported player leaves on the next
	-- resumption point; a failed one stays and TeleportInitFailed fires.
	headless.teleports, headless.teleportSettings = {}, {}
	do
		local players = game:GetService("Players")
		local teleporting, data, codes = {}, {}, {}
		local serverSettings, ids = {}, 0
		local routes = { "ReservedServerId", "VipServerId", "ReservedServerAccessCode", "ServerInstanceId" }
		local function newId()
			ids += 1
			return string.format("00000000-0000-4000-8000-%012x", ids)
		end
		-- Teleport data and settings cross servers as values. Instances, functions,
		-- signals and threads are removed with a warning, as Roblox logs an error.
		local function portable(value)
			local kind = typeof(value)
			if kind == "table" then
				local out = {}
				for k, v in value do
					k, v = portable(k), portable(v)
					if k ~= nil and v ~= nil then
						out[k] = v
					end
				end
				return out
			elseif
				kind == "Instance"
				or kind == "function"
				or kind == "thread"
				or kind == "RBXScriptSignal"
				or kind == "RBXScriptConnection"
			then
				env.warn("Removed " .. kind .. " value from teleport data")
				return nil
			end
			return value
		end
		method("TeleportOptions", "SetTeleportData", function(options, value)
			data[options] = portable(value)
		end)
		method("TeleportOptions", "GetTeleportData", function(options)
			return portable(data[options])
		end)
		-- The server routing field set, and how many are set (Roblox allows one).
		local function route(options)
			local found, count = nil, 0
			if options then
				for _, key in routes do
					if options[key] ~= "" then
						found, count = key, count + 1
					end
				end
				if options.ShouldReserveServer then
					found, count = "ShouldReserveServer", count + 1
				end
				if options.ForcePublicServer then
					count += 1
				end
			end
			return found, count
		end
		local function settingsOf(service)
			local root = clientRoot(service)
			if not root then
				return serverSettings
			end
			local id = root:GetService("Players").LocalPlayer.UserId
			headless.teleportSettings[id] = headless.teleportSettings[id] or {}
			return headless.teleportSettings[id]
		end
		local function settingKey(key)
			if type(key) == "number" then
				key = tostring(key)
			end
			assert(type(key) == "string", "Unable to cast value to std::string")
			return key
		end
		method("TeleportService", "SetTeleportSetting", function(service, key, value)
			settingsOf(service)[settingKey(key)] = portable(value)
		end)
		method("TeleportService", "GetTeleportSetting", function(service, key)
			return portable(settingsOf(service)[settingKey(key)])
		end)
		method("TeleportService", "GetLocalPlayerTeleportData", function(service)
			local root = clientRoot(service)
			if not root then
				error("GetLocalPlayerTeleportData can only be called from the client", 2)
			end
			local join = (headless.joinData or {})[root:GetService("Players").LocalPlayer.UserId]
			return if join then portable(join.TeleportData) else nil
		end)
		-- Players on this server are found here; others come from headless.userServers,
		-- keyed by user ID: {PlaceId = ..., JobId = ...}.
		method("TeleportService", "GetPlayerPlaceInstanceAsync", function(service, userId)
			userId = host.userIdOf(userId)
			if clientRoot(service) then
				error("GetPlayerPlaceInstanceAsync can only be called from the server", 2)
			end
			assert(type(userId) == "number", "Unable to cast value to int64")
			env.task.wait()
			if players:GetPlayerByUserId(userId) then
				return true, "", game.PlaceId, game.JobId
			end
			local where = (headless.userServers or {})[userId]
			if not where then
				error("User " .. userId .. " is not in a server of this experience", 2)
			end
			return false, "", where.PlaceId or 0, where.JobId or ""
		end)
		-- OnTeleport and TeleportInitFailed fire on the server and on the player's own client.
		local function own(player)
			for _, copy in host.replicas(player) do
				if copy.Parent and copy.Parent.LocalPlayer == copy then
					return copy
				end
			end
			return nil
		end
		local function changed(player, state, placeId)
			player.OnTeleport:fire(state, placeId, "")
			local copy = own(player)
			if copy then
				copy.OnTeleport:fire(state, placeId, "")
			end
		end
		local function failed(player, result, message, placeId, retry)
			game:GetService("TeleportService").TeleportInitFailed:fire(player, result, message, placeId, retry)
			local copy = own(player)
			if copy then
				local clone = retry:Clone()
				data[clone] = data[retry]
				local service = copy.Parent.Parent:GetService("TeleportService")
				service.TeleportInitFailed:fire(copy, result, message, placeId, clone)
			end
		end
		local function outcome(player, placeId, options, catch)
			if teleporting[player] then
				return Enum.TeleportResult.IsTeleporting, "The player is already teleporting"
			end
			local result, message = headless.teleport, nil
			if type(result) == "function" then
				local ok
				ok, result, message = pcall(result, player, placeId, options)
				if not ok and not catch then
					error(result, 0)
				elseif not ok then
					result, message = Enum.TeleportResult.Failure, tostring(result)
				end
			end
			if result == nil or result == true then
				result = Enum.TeleportResult.Success
			elseif result == false then
				result = Enum.TeleportResult.Failure
			end
			assert(
				typeof(result) == "EnumItem" and result.EnumType == Enum.TeleportResult,
				"headless.teleport must give a boolean or an Enum.TeleportResult"
			)
			if result ~= Enum.TeleportResult.Success and type(message) ~= "string" then
				message = "Teleport failed: " .. result.Name
			end
			return result, message
		end
		-- Retry options name the same destination, as TeleportInitFailed's do in Roblox.
		local function retryOptions(options, key, code, group, value)
			local retry = Instance.new("TeleportOptions")
			data[retry] = value
			if key == "ShouldReserveServer" then
				retry.ReservedServerAccessCode = code
			elseif key then
				retry[key] = options[key]
			elseif group then
				retry.ServerInstanceId = group
			elseif options and options.ForcePublicServer then
				retry.ForcePublicServer = true
			end
			return retry
		end
		local function teleport(name, list, placeId, options, value, catch)
			local key = route(options)
			local private, code
			if key == "ReservedServerId" or key == "VipServerId" then
				private = options[key]
			elseif key == "ReservedServerAccessCode" then
				code = options[key]
				codes[code] = codes[code] or newId()
				private = codes[code]
			elseif key == "ShouldReserveServer" then
				code, private = newId(), newId()
				codes[code] = private
			end
			local group = if #list > 1 and not key then newId() else nil
			local decided = {}
			for _, player in list do
				if player.Parent == players then
					table.insert(decided, { player, outcome(player, placeId, options, catch) })
				end
			end
			for _, row in decided do
				local player, result, message = row[1], row[2], row[3]
				table.insert(headless.teleports, {
					method = name,
					player = player,
					userId = player.UserId,
					placeId = placeId,
					teleportData = value,
					options = options,
					privateServerId = private,
					result = result,
					message = message,
				})
				changed(player, Enum.TeleportState.Started, placeId)
				if result == Enum.TeleportResult.Success then
					teleporting[player] = true
					env.task.defer(function()
						if player.Parent == players then
							changed(player, Enum.TeleportState.InProgress, placeId)
							headless.leave(player)
						end
						teleporting[player] = nil
					end)
				else
					env.task.defer(function()
						changed(player, Enum.TeleportState.Failed, placeId)
						failed(player, result, message, placeId, retryOptions(options, key, code, group, value))
					end)
				end
			end
			if not private then
				return nil
			end
			local out = Instance.new("TeleportAsyncResult")
			out.PrivateServerId, out.ReservedServerAccessCode = private, code or ""
			return out
		end
		-- The loading screen a player arrived with is headless.teleportGuis[userId], a
		-- ScreenGui; a client gets its own unparented copy, as the loaded place leaves
		-- it, unless headless.joinData says the player came from another experience.
		local arrived = {}
		method("TeleportService", "GetArrivingTeleportGui", function(service)
			local root = clientRoot(service)
			if not root then
				error("GetArrivingTeleportGui can only be called from the client", 2)
			end
			local me = root:GetService("Players").LocalPlayer
			if arrived[root] == nil then
				local gui = (headless.teleportGuis or {})[me.UserId]
				local join = (headless.joinData or {})[me.UserId] or {}
				local foreign = join.SourceGameId ~= nil and join.SourceGameId ~= game.GameId
				arrived[root] = if gui and not foreign then gui:Clone() else false
			end
			return arrived[root] or nil
		end)
		-- Experience details prompts run on a client for its own player, yield one frame
		-- and are appended to headless.experiencePrompts. headless.experienceJoin decides
		-- whether the player presses Join: true, false or nil, or a function(player,
		-- universeId). Join is disabled in Studio, as in Roblox. A join teleports the
		-- player through headless.teleport with place ID 0 and the universe ID recorded.
		headless.experiencePrompts = {}
		method("TeleportService", "PromptExperienceDetailsAsync", function(service, p, universeId)
			local root = clientRoot(service)
			local me = root and root:GetService("Players").LocalPlayer
			if not me or p ~= me then
				error("PromptExperienceDetailsAsync can only be called from the client with the LocalPlayer", 2)
			elseif type(universeId) ~= "number" or universeId % 1 ~= 0 then
				error(`Unable to cast {typeof(universeId)} to int64`, 2)
			end
			local player = host.original(me) or me
			table.insert(headless.experiencePrompts, { player = player, userId = player.UserId, universeId = universeId })
			env.task.wait()
			local rule = headless.experienceJoin
			local join = if type(rule) == "function" then rule(player, universeId) == true else rule == true
			if headless.studio or not join or player.Parent ~= players then
				return Enum.PromptExperienceDetailsResult.PromptClosed
			end
			teleport("PromptExperienceDetailsAsync", { player }, 0, nil, nil, true)
			headless.teleports[#headless.teleports].universeId = universeId
			return Enum.PromptExperienceDetailsResult.TeleportAttempted
		end)
		method("TeleportService", "TeleportAsync", function(service, placeId, list, options)
			if clientRoot(service) then
				error("TeleportAsync called from Client", 2)
			end
			if type(placeId) ~= "number" or placeId < 0 then
				error("Invalid placeId", 2)
			end
			if type(list) ~= "table" or #list == 0 then
				error("Players empty", 2)
			end
			local unique, seen = {}, {}
			for _, p in list do
				if typeof(p) ~= "Instance" or not p:IsA("Player") then
					error("List of players instances is incorrect", 2)
				end
				if not seen[p] then
					seen[p] = true
					table.insert(unique, p)
				end
			end
			if #unique > 50 then
				error("TeleportAsync cannot teleport more than 50 players at once", 2)
			end
			if options ~= nil and (typeof(options) ~= "Instance" or not options:IsA("TeleportOptions")) then
				error("TeleportOptions not of correct type", 2)
			end
			if select(2, route(options)) > 1 then
				error("Incompatible Parameters", 2)
			end
			env.task.wait()
			return teleport("TeleportAsync", unique, placeId, options, if options then data[options] else nil)
		end)
		-- The legacy Teleport does not yield. A client teleports its own player.
		method("TeleportService", "Teleport", function(service, placeId, player, value)
			if type(placeId) ~= "number" or placeId < 0 then
				error("Invalid placeId", 2)
			end
			local root = clientRoot(service)
			if root then
				local me = root:GetService("Players").LocalPlayer
				if player ~= nil and player ~= me then
					error("Teleport can only teleport the local player from a client", 2)
				end
				player = host.original(me)
			elseif typeof(player) ~= "Instance" or not player:IsA("Player") then
				error("Teleport needs a Player when called from the server", 2)
			end
			value = portable(value)
			env.task.defer(teleport, "Teleport", { player }, placeId, nil, value, true)
		end)
		-- The other deprecated teleports, which TeleportAsync and its options replaced.
		-- Their records name the spawnName given. Like Teleport, a client can move only
		-- its own player, and only the server reserves servers or moves others.
		local function older(name, placeId, list, key, setting, spawnName, value)
			local options = nil
			if key then
				options = Instance.new("TeleportOptions")
				options[key] = setting
			end
			local first = #headless.teleports + 1
			local result = teleport(name, list, placeId, options, value, true)
			for i = first, #headless.teleports do
				headless.teleports[i].spawnName = spawnName
			end
			return result
		end
		local function serverOnly(service, name)
			if clientRoot(service) then
				error(`{name} can only be called from the server`, 3)
			end
		end
		local function group(list)
			if #list == 0 then
				error("Players empty", 3)
			end
			for _, p in list do
				if typeof(p) ~= "Instance" or not p:IsA("Player") then
					error("List of players instances is incorrect", 3)
				end
			end
			return table.clone(list)
		end
		local function traveller(service, name, player)
			local root = clientRoot(service)
			local me = root and root:GetService("Players").LocalPlayer
			if me then
				if player ~= nil and player ~= me then
					error(`{name} can only teleport the local player from a client`, 3)
				end
				return host.original(me)
			elseif player == nil or not player:IsA("Player") then
				error(`{name} needs a Player when called from the server`, 3)
			end
			return player
		end
		method(
			"TeleportService",
			"TeleportToPlaceInstance",
			function(service, placeId, instanceId, player, spawnName, value)
				player = traveller(service, "TeleportToPlaceInstance", player)
				value = portable(value)
				env.task.defer(
					older,
					"TeleportToPlaceInstance",
					placeId,
					{ player },
					"ServerInstanceId",
					instanceId,
					spawnName,
					value
				)
			end
		)
		method("TeleportService", "TeleportToSpawnByName", function(service, placeId, spawnName, player, value)
			player = traveller(service, "TeleportToSpawnByName", player)
			value = portable(value)
			env.task.defer(older, "TeleportToSpawnByName", placeId, { player }, nil, nil, spawnName, value)
		end)
		method(
			"TeleportService",
			"TeleportToPrivateServer",
			function(service, placeId, code, list, spawnName, value)
				serverOnly(service, "TeleportToPrivateServer")
				list = group(list)
				value = portable(value)
				env.task.defer(
					older,
					"TeleportToPrivateServer",
					placeId,
					list,
					"ReservedServerAccessCode",
					code,
					spawnName,
					value
				)
			end
		)
		-- Gives the code that lets players into a new server and the server's ID.
		for _, name in { "ReserveServer", "ReserveServerAsync" } do
			method("TeleportService", name, function(service)
				serverOnly(service, name)
				env.task.wait()
				local code = newId()
				codes[code] = codes[code] or newId()
				return code, codes[code]
			end)
		end
		-- The party arrives in one server, whose ID it returns.
		method("TeleportService", "TeleportPartyAsync", function(service, placeId, list, value)
			serverOnly(service, "TeleportPartyAsync")
			list = group(list)
			value = portable(value)
			env.task.wait()
			local options = older("TeleportPartyAsync", placeId, list, "ShouldReserveServer", true, nil, value)
			return options.PrivateServerId
		end)
	end
	-- RequestStreamAroundAsync streams in what lies around the position, when
	-- streaming is on, yields one frame and appends {player, position, timeOut} to
	-- headless.streamRequests. headless.replicationFoci[player] lists the parts
	-- added with AddReplicationFocus, which clients.luau streams around.
	headless.streamRequests, headless.replicationFoci = {}, {}
	local function clientSide(obj)
		local root = obj:FindFirstAncestorOfClass("DataModel")
		return root ~= nil and root ~= game
	end
	method("Player", "RequestStreamAroundAsync", function(player, position, timeOut)
		if typeof(position) ~= "Vector3" then
			error(`Unable to cast {typeof(position)} to Vector3`, 2)
		end
		local who = host.original(player) or player
		table.insert(headless.streamRequests, {
			player = who,
			position = position,
			timeOut = if type(timeOut) == "number" then timeOut else 0,
		})
		if host.streamAround then
			host.streamAround(who, position, if type(timeOut) == "number" then timeOut else 0)
		end
		env.task.wait()
	end)
	local function focusPart(part)
		if typeof(part) ~= "Instance" or not part:IsA("BasePart") then
			error(`Unable to cast {typeof(part)} to BasePart`, 3)
		end
	end
	method("Player", "AddReplicationFocus", function(player, part)
		focusPart(part)
		if clientSide(player) then
			return
		end
		local list = headless.replicationFoci[player] or {}
		headless.replicationFoci[player] = list
		if not table.find(list, part) then
			table.insert(list, part)
		end
	end)
	method("Player", "RemoveReplicationFocus", function(player, part)
		focusPart(part)
		local list = headless.replicationFoci[player]
		local at = list and table.find(list, part)
		if at and not clientSide(player) then
			table.remove(list, at)
		end
	end)
	-- Models keep the players they persist for on the server; a client asks about its
	-- own player. A client's Add and Remove change nothing.
	local persistent = {}
	local function persistentFor(player)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error("PersistentPerPlayer player not specified.", 3)
		end
	end
	method("Model", "AddPersistentPlayer", function(model, player)
		persistentFor(player)
		if clientSide(model) then
			return
		end
		local list = persistent[model] or {}
		persistent[model] = list
		if not table.find(list, player) then
			table.insert(list, player)
		end
	end)
	method("Model", "RemovePersistentPlayer", function(model, player)
		persistentFor(player)
		local list = persistent[model]
		local at = list and table.find(list, player)
		if at and not clientSide(model) then
			table.remove(list, at)
		end
	end)
	method("Model", "GetPersistentPlayers", function(model)
		local list = {}
		if clientSide(model) then
			local me = model:FindFirstAncestorOfClass("DataModel"):GetService("Players").LocalPlayer
			local original = host.original(model)
			if me and original and table.find(persistent[original] or {}, host.original(me)) then
				table.insert(list, me)
			end
			return list
		end
		for _, player in persistent[model] or {} do
			if player.Parent == game:GetService("Players") then
				table.insert(list, player)
			end
		end
		return list
	end)
	property("Workspace", "PersistentLoaded", function(o)
		return host.event(o, "PersistentLoaded")
	end)
	method("WorldRoot", "BulkMoveTo", function(_, parts, frames)
		assert(#parts == #frames, "Different part and transform counts")
		host.moveRoots(parts, function(_, i)
			return frames[i]
		end)
	end)
	local function project(cam, point)
		local view = cam.ViewportSize
		local pos = cam.CFrame:PointToObjectSpace(point)
		local z = -pos.Z
		local scale = view.Y / (2 * math.tan(math.rad(cam.FieldOfView / 2)) * z)
		local x, y = view.X / 2 + pos.X * scale, view.Y / 2 - pos.Y * scale
		return Vector3.new(x, y, z), z > 0 and x >= 0 and y >= 0 and x <= view.X and y <= view.Y
	end
	local function unproject(cam, x, y, depth)
		local v = cam.ViewportSize
		local f = v.Y / (2 * math.tan(math.rad(cam.FieldOfView / 2)))
		local d = cam.CFrame:VectorToWorldSpace(Vector3.new(x - v.X / 2, v.Y / 2 - y, -f)).Unit
		return Ray.new(cam.CFrame.Position + d * (depth or 0), d)
	end
	-- Screen points count from below the top bar; viewport points from the screen's corner.
	method("Camera", "WorldToViewportPoint", project)
	method("Camera", "WorldToScreenPoint", function(cam, point)
		local at, visible = project(cam, point)
		local inset = host.guiInset()
		return at - Vector3.new(inset.X, inset.Y, 0), visible
	end)
	method("Camera", "ScreenPointToRay", function(cam, x, y, depth)
		local inset = host.guiInset()
		return unproject(cam, x + inset.X, y + inset.Y, depth)
	end)
	method("Camera", "ViewportPointToRay", unproject)
	-- SetRoll works on a Scriptable camera and is lost when CameraType changes.
	local rolls = {}
	method("Camera", "SetRoll", function(cam, angle)
		if type(angle) ~= "number" then
			error(`Unable to cast {typeof(angle)} to float`, 2)
		end
		if cam.CameraType ~= Enum.CameraType.Scriptable then
			env.warn("SetRoll requires CameraType Scriptable")
			return
		end
		rolls[cam] = angle
	end)
	method("Camera", "GetRoll", function(cam)
		return rolls[cam] or 0
	end)
	local afterCameraType = host.afterWrite.CameraType
	host.afterWrite.CameraType = function(o, v, ...)
		if afterCameraType then
			afterCameraType(o, v, ...)
		end
		if o.ClassName == "Camera" and v ~= Enum.CameraType.Scriptable then
			rolls[o] = nil
		end
	end
	-- No VR head is simulated, so only the roll changes what is rendered.
	method("Camera", "GetRenderCFrame", function(cam)
		return cam.CFrame * CFrame.Angles(0, 0, rolls[cam] or 0)
	end)
	-- The diagonal and longest-axis fields of view follow from the vertical FieldOfView
	-- and the fullscreen area, headless.viewport. Setting either sets FieldOfView, which
	-- stays within 1 to 120 degrees. NearPlaneZ is -0.5, Roblox's desktop value. When the
	-- viewport changes, a current camera whose FieldOfViewMode a script set to Diagonal or
	-- MaxAxis keeps that angle on the next frame and its FieldOfView changes instead.
	do
		local derive, expect = host.derivedProps.derive, host.derivedProps.expect
		local function screen()
			return headless.viewport or Vector2.new(1280, 720)
		end
		-- The diagonal and the longer axis's angle for a vertical one, and back. Studio's
		-- diagonal angle adds the squares of the other tangents and leaves out the root.
		local function ratio(key, view)
			return if key == "DiagonalFieldOfView" then 1 + (view.X / view.Y) ^ 2 else math.max(view.X, view.Y) / view.Y
		end
		local function widen(key, fov, view)
			local t = math.tan(math.rad(fov) / 2)
			return math.deg(2 * math.atan((if key == "DiagonalFieldOfView" then t * t else t) * ratio(key, view)))
		end
		local function vertical(key, wide, view)
			local t = math.tan(math.rad(wide) / 2) / ratio(key, view)
			return math.deg(2 * math.atan(if key == "DiagonalFieldOfView" then math.sqrt(t) else t))
		end
		local function angle(key)
			return {
				function(cam)
					return Vector3.new(widen(key, cam.FieldOfView, cam.ViewportSize), 0, 0).X
				end,
				function(cam, v)
					expect(key, "number", v)
					if v == v then
						local fov = vertical(key, v, cam.ViewportSize)
						-- An angle no view has leaves the camera without one.
						if fov == fov then
							cam.FieldOfView = fov
						else
							host.rawSet(cam, "FieldOfView", fov)
						end
					end
					return true
				end,
			}
		end
		-- Assigning these does nothing.
		local function fixed(v)
			return {
				function()
					return v
				end,
				function()
					return true
				end,
			}
		end
		derive("Camera", {
			-- Setting CameraSubject to nil keeps the previous subject.
			CameraSubject = {
				host.derivedProps.stored("CameraSubject", nil),
				function(_, v)
					return v == nil or nil
				end,
			},
			DiagonalFieldOfView = angle("DiagonalFieldOfView"),
			MaxAxisFieldOfView = angle("MaxAxisFieldOfView"),
			OrthographicSize = fixed(35),
			ViewStretch = fixed(1),
			NearPlaneZ = {
				function()
					return -0.5
				end,
			},
			FieldOfView = {
				host.derivedProps.stored("FieldOfView", 70),
				function(cam, v)
					expect("FieldOfView", "number", v)
					if v < 1 or v > 120 then
						cam.FieldOfView = math.clamp(v, 1, 120)
						return true
					end
					return nil
				end,
			},
		})
		local kept, watcher = {}, nil
		local function watch()
			for cam, view in kept do
				local mode = cam.FieldOfViewMode
				if mode == Enum.FieldOfViewMode.Vertical then
					kept[cam] = nil
				else
					local now, ws = screen(), cam.Parent
					if now ~= view and ws and ws:IsA("Workspace") and ws.CurrentCamera == cam then
						local key = `{mode.Name}FieldOfView`
						cam.FieldOfView = vertical(key, widen(key, cam.FieldOfView, view), now)
						kept[cam] = now
					end
				end
			end
			-- An idle clock keeps jumping between waits.
			if next(kept) == nil and watcher then
				watcher:Disconnect()
				watcher = nil
			end
		end
		local afterMode = host.afterWrite.FieldOfViewMode
		host.afterWrite.FieldOfViewMode = function(o, v, ...)
			if afterMode then
				afterMode(o, v, ...)
			end
			if o.ClassName == "Camera" and v ~= Enum.FieldOfViewMode.Vertical then
				kept[o] = kept[o] or screen()
				watcher = watcher or heartbeat:Connect(watch)
			end
		end
	end
	-- Every part a ray from the camera to each point passes through, up to any
	-- terrain that hides the point; ignored instances and their descendants are skipped.
	method("Camera", "GetPartsObscuringTarget", function(cam, points, ignore)
		local world = cam:FindFirstAncestorOfClass("Workspace") or env.workspace
		local params = env.RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		local skip = table.clone(ignore or {})
		local found, seen = {}, {}
		local origin = cam.CFrame.Position
		for _, point in points do
			params.FilterDescendantsInstances = skip
			local passed = {}
			while true do
				local hit = world:Raycast(origin, point - origin, params)
				if not hit or hit.Instance:IsA("Terrain") then
					break
				end
				table.insert(passed, hit.Instance)
				params:AddToFilter(hit.Instance)
			end
			for _, part in passed do
				if not seen[part] then
					seen[part] = true
					table.insert(found, part)
				end
			end
		end
		return found
	end)
	-- ZoomToExtents keeps the camera's rotation and backs it away from the box's center
	-- until a sphere around the box's world-aligned bounds fits the narrower field of
	-- view, as Roblox does; the sphere's radius is at least half a stud. Focus moves to
	-- the center.
	method("Camera", "ZoomToExtents", function(cam, cf, size)
		if typeof(cf) ~= "CFrame" then
			error(`Unable to cast {typeof(cf)} to CoordinateFrame`, 2)
		elseif typeof(size) ~= "Vector3" then
			error(`Unable to cast {typeof(size)} to Vector3`, 2)
		end
		local h, r, u, l = size:Abs() / 2, cf.RightVector, cf.UpVector, cf.LookVector
		local bounds = r:Abs() * h.X + u:Abs() * h.Y + l:Abs() * h.Z
		local radius = math.max(bounds.Magnitude, 0.5)
		local view = cam.ViewportSize
		local vertical = math.rad(cam.FieldOfView) / 2
		local horizontal = math.atan(math.tan(vertical) * view.X / math.max(view.Y, 1))
		local distance = radius / math.sin(math.min(vertical, horizontal))
		local rotation = cam.CFrame.Rotation
		cam.CFrame = CFrame.new(cf.Position - rotation.LookVector * distance) * rotation
		cam.Focus = CFrame.new(cf.Position)
	end)
	-- The deprecated Interpolate moves a Scriptable camera's position and Focus linearly
	-- on the virtual clock, facing the Focus, then fires InterpolationFinished. A newer
	-- call replaces the running one, which then never finishes.
	local interpolations = {}
	method("Camera", "Interpolate", function(cam, endPos, endFocus, duration)
		if typeof(endPos) ~= "CFrame" or typeof(endFocus) ~= "CFrame" then
			error("Unable to cast value to CoordinateFrame", 2)
		elseif type(duration) ~= "number" then
			error(`Unable to cast {typeof(duration)} to float`, 2)
		elseif cam.CameraType ~= Enum.CameraType.Scriptable then
			error("Interpolate can only be used if CameraType is Scriptable", 2)
		end
		local from, focus, start = cam.CFrame, cam.Focus, env.time()
		local token = {}
		interpolations[cam] = token
		local connection
		connection = heartbeat:Connect(function()
			if interpolations[cam] ~= token then
				connection:Disconnect()
				return
			end
			local alpha = if duration > 0 then math.min(1, (env.time() - start) / duration) else 1
			local position = from.Position:Lerp(endPos.Position, alpha)
			local look = focus:Lerp(endFocus, alpha)
			cam.Focus = look
			cam.CFrame = if (look.Position - position).Magnitude > 1e-6
				then CFrame.lookAt(position, look.Position)
				else CFrame.new(position) * endPos.Rotation
			if alpha >= 1 then
				interpolations[cam] = nil
				connection:Disconnect()
				host.event(cam, "InterpolationFinished"):fire()
			end
		end)
	end)
	property("Camera", "InterpolationFinished", function(o)
		return host.event(o, "InterpolationFinished")
	end)
	for _, class in { "Seat", "VehicleSeat" } do
		method(class, "Sit", function(seat, h)
			if typeof(h) ~= "Instance" or not h:IsA("Humanoid") then
				error(`Unable to cast {typeof(h)} to Humanoid`, 2)
			end
			host.sit(seat, h)
		end)
	end
end
