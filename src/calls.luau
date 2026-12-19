-- SocialService calls, link sharing, feedback prompts and self view. Nothing
-- reaches Roblox: prompts are recorded on headless and the player's answers
-- come from fixtures on the next resumption point.
return function(host, env)
	local headless, method, property = env.headless, host.method, host.property
	local players = game:GetService("Players")
	for _, name in { "CallInviteStateChanged", "PhoneBookPromptClosed", "ShareSheetClosed" } do
		property("SocialService", name, function(o)
			return host.event(o, name)
		end)
	end
	local callbacks = {}
	property("SocialService", "OnCallInviteInvoked", function(o)
		return callbacks[o]
	end)
	host.setter("SocialService", "OnCallInviteInvoked", function(o, fn)
		if fn ~= nil and type(fn) ~= "function" then
			error(`Unable to assign property OnCallInviteInvoked. function expected, got {typeof(fn)}`, 3)
		end
		callbacks[o] = fn
	end)
	local function player(p, n, name)
		if typeof(p) ~= "Instance" or not p:IsA("Player") then
			error(`invalid argument #{n} to '{name}' (Player expected, got {typeof(p)})`, 3)
		end
		return host.original(p) or p
	end
	-- Fires an event on the server's SocialService and the player's client copy.
	local function everywhere(original, name, ...)
		host.event(game:GetService("SocialService"), name):fire(original, ...)
		for _, copy in host.replicas(original) do
			host.event(copy.Parent.Parent:GetService("SocialService"), name):fire(copy, ...)
		end
	end
	local function onClient(original, name, ...)
		for _, copy in host.replicas(original) do
			host.event(copy.Parent.Parent:GetService("SocialService"), name):fire(copy, ...)
		end
	end
	local function fromClient(social)
		local root = social:FindFirstAncestorOfClass("DataModel")
		return root ~= nil and root ~= game
	end
	local function localPlayer(social, name)
		local me = fromClient(social) and social.Parent:GetService("Players").LocalPlayer
		if not me then
			error(`{name} can only be called from a client`, 3)
		end
		return host.original(me) or me
	end

	-- headless.canCall decides CanSendCallInviteAsync: nil allows every player, and
	-- a boolean or function(player) decides instead.
	local function canCall(original)
		local rule = headless.canCall
		if type(rule) == "function" then
			return rule(original) == true
		elseif rule ~= nil then
			return rule == true
		end
		return true
	end
	method("SocialService", "CanSendCallInviteAsync", function(_, p)
		local original = player(p, 1, "CanSendCallInviteAsync")
		env.task.wait()
		return canCall(original)
	end)
	-- PromptPhoneBook appends {Player, Tag, Eligible} to headless.phoneBookPrompts.
	-- On the next resumption point the player answers from headless.phoneBook, a
	-- table or function(player, tag) returning one: {UserIds, Answer} places a call
	-- to those users, then Answer (an InviteState) arrives a frame later; nil
	-- closes the phone book. A placed call runs the server's OnCallInviteInvoked
	-- with the tag and every participant's user ID, the caller first, and is
	-- appended to headless.calls as {Caller, Tag, Participants, PlaceId,
	-- ReservedServerAccessCode, State}. The phone book then closes. Nobody is
	-- teleported.
	headless.phoneBookPrompts, headless.calls = {}, {}
	method("SocialService", "PromptPhoneBook", function(_, p, tag)
		local original = player(p, 1, "PromptPhoneBook")
		if type(tag) ~= "string" then
			error(`invalid argument #2 to 'PromptPhoneBook' (string expected, got {typeof(tag)})`, 2)
		end
		local eligible = canCall(original)
		table.insert(headless.phoneBookPrompts, { Player = original, Tag = tag, Eligible = eligible })
		if not eligible then
			return
		end
		env.task.defer(function()
			if original.Parent ~= players then
				return
			end
			local answer = headless.phoneBook
			if type(answer) == "function" then
				answer = answer(original, tag)
			end
			if type(answer) == "table" and type(answer.UserIds) == "table" and #answer.UserIds > 0 then
				local ids = { original.UserId }
				for _, id in answer.UserIds do
					table.insert(ids, host.userIdOf(id) or id)
				end
				local call = { Caller = original, Tag = tag, Participants = ids, State = Enum.InviteState.Placed }
				table.insert(headless.calls, call)
				everywhere(original, "CallInviteStateChanged", Enum.InviteState.Placed)
				local fn = callbacks[game:GetService("SocialService")]
				if fn then
					local ok, target = pcall(fn, tag, table.clone(ids))
					if ok and type(target) == "table" then
						call.PlaceId, call.ReservedServerAccessCode = target.PlaceId, target.ReservedServerAccessCode
					elseif not ok then
						warn(`OnCallInviteInvoked failed: {target}`)
					end
				end
				onClient(original, "PhoneBookPromptClosed")
				local result = answer.Answer
				if typeof(result) == "EnumItem" and result.EnumType == Enum.InviteState and result ~= Enum.InviteState.Placed then
					env.task.wait()
					call.State = result
					if original.Parent == players then
						everywhere(original, "CallInviteStateChanged", result)
					end
				end
			else
				onClient(original, "PhoneBookPromptClosed")
			end
		end)
	end)

	-- Link sharing is server-only. Each link is appended to headless.sharedLinks
	-- as {Player, FallbackLinkId, ExpirationSeconds, PreviewTitle,
	-- PreviewDescription, PreviewAssetId, LaunchData}, and the share sheet closes
	-- on the next resumption point unless headless.shareSheetOpen is true. Launch
	-- data over 200 characters is refused, as for experience deep links.
	headless.sharedLinks = {}
	local OPTIONS = {
		FallbackLinkId = "string",
		ExpirationSeconds = "number",
		PreviewTitle = "string",
		PreviewDescription = "string",
		PreviewAssetId = "number",
		LaunchData = "string",
	}
	method("SocialService", "PromptLinkSharingAsync", function(social, p, options)
		if fromClient(social) then
			error("PromptLinkSharingAsync can only be called from the server", 2)
		end
		local original = player(p, 1, "PromptLinkSharingAsync")
		if options ~= nil and type(options) ~= "table" then
			error(`invalid argument #2 to 'PromptLinkSharingAsync' (Dictionary expected, got {typeof(options)})`, 2)
		end
		local link = { Player = original, ExpirationSeconds = 86400 }
		for key, value in options or {} do
			local kind = OPTIONS[key]
			if not kind then
				error(`PromptLinkSharingAsync does not take the option {tostring(key)}`, 2)
			elseif type(value) ~= kind then
				error(`PromptLinkSharingAsync's {key} must be a {kind}, got {typeof(value)}`, 2)
			end
			link[key] = if key == "ExpirationSeconds" then math.floor(value) else value
		end
		env.task.wait()
		local R = Enum.PromptLinkSharingResult
		if original.Parent ~= players then
			return R.PlayerLeft
		elseif link.LaunchData and #link.LaunchData > 200 then
			return R.InvalidLaunchData
		end
		table.insert(headless.sharedLinks, link)
		if headless.shareSheetOpen ~= true then
			env.task.defer(function()
				if original.Parent == players then
					host.event(game:GetService("SocialService"), "ShareSheetClosed"):fire(original)
				end
			end)
		end
		return R.Success
	end)
	-- headless.closeShareSheet(player) closes a sheet left open.
	function headless.closeShareSheet(p)
		host.event(game:GetService("SocialService"), "ShareSheetClosed"):fire(host.original(p) or p)
	end

	-- Feedback prompts come from a client and are appended to
	-- headless.feedbackPrompts as {Player, FeedbackType, Eligible}. The prompt
	-- closes on the next frame. The experience owner may not give feedback, and
	-- a player may give it once a virtual day.
	headless.feedbackPrompts = {}
	local lastFeedback = {}
	method("SocialService", "PromptFeedbackSubmissionAsync", function(social, options)
		local me = localPlayer(social, "PromptFeedbackSubmissionAsync")
		if options ~= nil and type(options) ~= "table" then
			error(`invalid argument #1 to 'PromptFeedbackSubmissionAsync' (Dictionary expected, got {typeof(options)})`, 2)
		end
		local kind = (options or {}).FeedbackType or Enum.FeedbackType.Feedback
		if typeof(kind) ~= "EnumItem" or kind.EnumType ~= Enum.FeedbackType then
			error(`PromptFeedbackSubmissionAsync's FeedbackType must be a FeedbackType, got {typeof(kind)}`, 2)
		end
		local now = env.os.time()
		local eligible = true
		if kind == Enum.FeedbackType.Feedback then
			local owner = game.CreatorType == Enum.CreatorType.User and me.UserId == game.CreatorId
			eligible = not owner and (lastFeedback[me.UserId] == nil or now - lastFeedback[me.UserId] >= 86400)
			if eligible then
				lastFeedback[me.UserId] = now
			end
		end
		table.insert(headless.feedbackPrompts, { Player = me, FeedbackType = kind, Eligible = eligible })
		env.task.wait()
	end)

	-- The self view of each player is headless.selfViews[userId] = {Visible,
	-- Position}. LastPosition keeps the position it had.
	headless.selfViews = {}
	method("SocialService", "ShowSelfView", function(social, position)
		local me = localPlayer(social, "ShowSelfView")
		position = position or Enum.SelfViewPosition.LastPosition
		if typeof(position) ~= "EnumItem" or position.EnumType ~= Enum.SelfViewPosition then
			error(`invalid argument #1 to 'ShowSelfView' (SelfViewPosition expected, got {typeof(position)})`, 2)
		end
		local view = headless.selfViews[me.UserId] or { Visible = false, Position = Enum.SelfViewPosition.LastPosition }
		view.Visible = true
		if position ~= Enum.SelfViewPosition.LastPosition then
			view.Position = position
		end
		headless.selfViews[me.UserId] = view
	end)
	method("SocialService", "HideSelfView", function(social)
		local me = localPlayer(social, "HideSelfView")
		local view = headless.selfViews[me.UserId]
		if view then
			view.Visible = false
		end
	end)
end
