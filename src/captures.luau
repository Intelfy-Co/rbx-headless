-- CaptureService on clients: screenshots, video captures, the player's captures
-- gallery, save and share prompts, gallery permission and uploads, with outcomes
-- from headless.captures and a record of each call in headless.captureLog. Nothing
-- is rendered or recorded, so a capture holds only its metadata.
return function(host, env)
	local method, headless, task = host.method, env.headless, env.task
	headless.captures = headless.captures or {}
	headless.captureLog = {}
	local fixture = function()
		return headless.captures or {}
	end
	local function log(entry)
		table.insert(headless.captureLog, entry)
	end
	local function shown(v)
		return if type(v) == "number" then "double" else typeof(v)
	end

	-- Every method runs on a client, for its LocalPlayer.
	local function me(svc, name)
		local players = svc.Parent and svc.Parent:FindFirstChildOfClass("Players")
		local player = players and players.LocalPlayer
		if not player then
			error(`{name} can only be called from a client`, 3)
		end
		return player
	end
	local function playerOf(p)
		return host.original and host.original(p) or p
	end
	local function fire(svc, name, ...)
		host.event(svc, name):fire(...)
	end
	for _, name in { "CaptureBegan", "CaptureEnded", "UserCaptureSaved" } do
		host.property("CaptureService", name, function(o)
			return host.event(o, name)
		end)
	end
	local function callback(v, n, name)
		if type(v) ~= "function" then
			error(if v == nil then `Argument {n} missing or nil` else `Unable to cast {shown(v)} to function`, 3)
		end
		return v
	end

	-- Captures keep their metadata here; ones a script made itself read defaults.
	local info, temp = {}, 0
	local function newCapture(class, kind, length)
		local c = Instance.new(class)
		info[c] = {
			time = env.DateTime.now(),
			kind = kind,
			place = env.game.PlaceId,
			universe = env.game.GameId,
			localId = "",
			length = length or 0,
		}
		return c
	end
	local function infoOf(c)
		local i = info[c]
		if not i then
			i = { time = env.DateTime.now(), kind = Enum.CaptureType.Screenshot, place = 0, universe = 0, localId = "", length = 0 }
			if c:IsA("VideoCapture") then
				i.kind = Enum.CaptureType.Video
			end
			info[c] = i
		end
		return i
	end
	local function reader(key)
		return {
			function(c)
				return infoOf(c)[key]
			end,
		}
	end
	host.derive("Capture", {
		CaptureTime = reader("time"),
		CaptureType = reader("kind"),
		SourcePlaceId = reader("place"),
		SourceUniverseId = reader("universe"),
		LocalId = reader("localId"),
		-- No file is written.
		FilePathString = {
			function()
				return ""
			end,
		},
	})
	host.derive("VideoCapture", { TimeLength = reader("length") })
	local function tempId()
		temp += 1
		return `rbxtemp://capture{temp}`
	end

	-- Each player's gallery starts from headless.captures.gallery[userId], a list of
	-- Capture objects or tables of CaptureType, CaptureTime, SourcePlaceId,
	-- SourceUniverseId, TimeLength and Eligible, and gains the captures they save.
	local galleries, granted, ineligible = {}, {}, {}
	local function galleryOf(player)
		local id = player.UserId
		if not galleries[id] then
			local list = {}
			for _, entry in (fixture().gallery or {})[id] or {} do
				if typeof(entry) == "Instance" and entry:IsA("Capture") then
					table.insert(list, entry)
					continue
				end
				local kind = entry.CaptureType
				if type(kind) == "string" then
					kind = (Enum.CaptureType :: any)[kind]
				end
				kind = kind or Enum.CaptureType.Screenshot
				local video = kind == Enum.CaptureType.Video
				local c = newCapture(if video then "VideoCapture" else "ScreenshotCapture", kind, entry.TimeLength)
				local i = info[c]
				i.time = entry.CaptureTime or i.time
				i.place = entry.SourcePlaceId or i.place
				i.universe = entry.SourceUniverseId or i.universe
				i.localId = tempId()
				host.takenPictures[i.localId] = i.picture
				if entry.Eligible == false then
					ineligible[c] = true
				end
				table.insert(list, c)
			end
			galleries[id] = list
		end
		return galleries[id]
	end
	local function inGallery(player, c)
		return table.find(galleryOf(player), c) ~= nil
	end
	-- A fixture answer: a value, or a function of the call's details.
	local function answer(key, default, ...)
		local v = fixture()[key]
		if type(v) == "function" then
			v = v(...)
		end
		if v == nil then
			return default
		end
		return v
	end

	-- CaptureScreenshot gives a temporary contentId, which is not in the gallery.
	method("CaptureService", "CaptureScreenshot", function(svc, onReady)
		local player = me(svc, "CaptureScreenshot")
		callback(onReady, 1)
		fire(svc, "CaptureBegan", Enum.CaptureType.Screenshot)
		local id = tempId()
		log({ kind = "screenshot", player = playerOf(player), contentId = id })
		-- With the game's interface and without Roblox's, as Studio takes it.
		host.takePicture(playerOf(player), id, true, false)
		task.delay(0, function()
			fire(svc, "CaptureEnded", Enum.CaptureType.Screenshot)
			onReady(id)
		end)
	end)
	-- headless.captures.screenshot is a ScreenshotCaptureResult to fail with.
	method("CaptureService", "TakeScreenshotCaptureAsync", function(svc, onReady, params)
		local player = me(svc, "TakeScreenshotCaptureAsync")
		callback(onReady, 1)
		if params ~= nil and type(params) ~= "table" then
			error(`Unable to cast {shown(params)} to CaptureParams`, 2)
		end
		local mode = params and params.UICaptureMode
		if mode ~= nil and not (typeof(mode) == "EnumItem" and mode.EnumType == Enum.UICaptureMode) then
			error("UICaptureMode must be a UICaptureMode", 2)
		end
		local result = answer("screenshot", Enum.ScreenshotCaptureResult.Success, playerOf(player))
		fire(svc, "CaptureBegan", Enum.CaptureType.Screenshot)
		local capture = if result == Enum.ScreenshotCaptureResult.Success
			then newCapture("ScreenshotCapture", Enum.CaptureType.Screenshot)
			else nil
		log({ kind = "screenshot", player = playerOf(player), capture = capture, uiCaptureMode = mode or Enum.UICaptureMode.None })
		if capture then
			infoOf(capture).picture = host.takePicture(playerOf(player), nil, mode == Enum.UICaptureMode.All, true)
		end
		task.delay(0, function()
			fire(svc, "CaptureEnded", Enum.CaptureType.Screenshot)
			onReady(result, capture)
		end)
	end)

	-- A video records until StopVideoCapture or 30 seconds, whichever comes first.
	-- headless.captures.video is a VideoCaptureStartedResult to refuse with.
	local recording = {}
	local function finish(svc, player, result)
		local r = recording[player]
		if not r then
			return
		end
		recording[player] = nil
		local capture = newCapture("VideoCapture", Enum.CaptureType.Video, math.min(host.clock() - r.started, 30))
		info[capture].time = r.time
		fire(svc, "CaptureEnded", Enum.CaptureType.Video)
		task.spawn(r.onReady, result, capture)
	end
	method("CaptureService", "StartVideoCaptureAsync", function(svc, onReady, _params)
		local player = me(svc, "StartVideoCaptureAsync")
		callback(onReady, 1)
		task.wait()
		if recording[player] then
			return Enum.VideoCaptureStartedResult.CapturingAlready
		end
		local result = answer("video", Enum.VideoCaptureStartedResult.Success, playerOf(player))
		log({ kind = "video", player = playerOf(player), result = result })
		if result ~= Enum.VideoCaptureStartedResult.Success then
			return result
		end
		local r = { onReady = onReady, started = host.clock(), time = env.DateTime.now() }
		recording[player] = r
		fire(svc, "CaptureBegan", Enum.CaptureType.Video)
		task.delay(30, function()
			if recording[player] == r then
				finish(svc, player, Enum.VideoCaptureResult.TimeLimitReached)
			end
		end)
		return result
	end)
	method("CaptureService", "StopVideoCapture", function(svc)
		finish(svc, me(svc, "StopVideoCapture"), Enum.VideoCaptureResult.Success)
	end)

	-- Prompts answer on the next frame: headless.captures.save decides each capture
	-- (a boolean, or a function of the player and the capture), share decides a
	-- share (or a function of the player, capture and launch data), and permission
	-- the gallery prompt. Each declines by default.
	local function captureArg(v)
		if typeof(v) == "Content" then
			return v.Object or v.Uri
		end
		return v
	end
	method("CaptureService", "PromptSaveCapturesToGallery", function(svc, list, onResult)
		local player = me(svc, "PromptSaveCapturesToGallery")
		if type(list) ~= "table" then
			error(`Unable to cast {shown(list)} to Array`, 2)
		end
		for _, item in list do
			if type(item) ~= "string" and not (typeof(item) == "Instance" and item:IsA("Capture")) then
				error("Captures must be contentIds or Capture objects", 2)
			end
		end
		callback(onResult, 2)
		local p = playerOf(player)
		log({ kind = "save", player = p, captures = table.clone(list) })
		task.delay(0, function()
			local results = {}
			for _, item in list do
				local saved = answer("save", false, p, item) == true
				results[item] = saved
				-- Saved Capture objects join the gallery; temporary screenshots do not.
				if saved and typeof(item) == "Instance" and not inGallery(player, item) then
					local i = infoOf(item)
					i.localId = tempId()
					host.takenPictures[i.localId] = i.picture
					table.insert(galleryOf(player), item)
				end
			end
			onResult(results)
		end)
	end)
	method("CaptureService", "PromptShareCapture", function(svc, content, launchData, onAccepted, onDenied)
		local player = me(svc, "PromptShareCapture")
		local capture = captureArg(content)
		if type(capture) ~= "string" and not (typeof(capture) == "Instance" and capture:IsA("Capture")) then
			error(`Unable to cast {shown(content)} to Content`, 2)
		end
		if launchData ~= nil and type(launchData) ~= "string" then
			error(`Unable to cast {shown(launchData)} to string`, 2)
		end
		local p = playerOf(player)
		log({ kind = "share", player = p, capture = capture, launchData = launchData or "" })
		task.delay(0, function()
			local fn = if answer("share", false, p, capture, launchData or "") == true then onAccepted else onDenied
			if type(fn) == "function" then
				fn()
			end
		end)
	end)
	method("CaptureService", "PromptCaptureGalleryPermissionAsync", function(svc, permission)
		local player = me(svc, "PromptCaptureGalleryPermissionAsync")
		if not (typeof(permission) == "EnumItem" and permission.EnumType == Enum.CaptureGalleryPermission) then
			error(`Unable to cast {shown(permission)} to CaptureGalleryPermission`, 2)
		end
		local p = playerOf(player)
		log({ kind = "permission", player = p, permission = permission })
		task.wait()
		local ok = answer("permission", false, p, permission) == true
		if ok then
			granted[player.UserId] = true
		end
		return ok
	end)

	-- The gallery, newest first, in pages of 50 (Roblox does not document the size),
	-- of the current experience's captures unless readFromAllEligibleExperiences.
	local pageState = {}
	method("CaptureService", "ReadCapturesFromGalleryAsync", function(svc, filters, all)
		local player = me(svc, "ReadCapturesFromGalleryAsync")
		filters = if filters == nil then {} else filters
		if type(filters) ~= "table" then
			error(`Unable to cast {shown(filters)} to Array`, 2)
		end
		task.wait()
		if not granted[player.UserId] then
			return Enum.ReadCapturesFromGalleryResult.NeedPermission, nil
		end
		local list = {}
		for _, c in galleryOf(player) do
			local i = infoOf(c)
			if (#filters == 0 or table.find(filters, i.kind)) and (all == true or i.universe == env.game.GameId) then
				table.insert(list, c)
			end
		end
		table.sort(list, function(a, b)
			return infoOf(a).time.UnixTimestampMillis > infoOf(b).time.UnixTimestampMillis
		end)
		local pages = Instance.new("CapturesPages")
		pages.IsFinished = #list <= 50
		pageState[pages] = { list = list, first = 1 }
		return Enum.ReadCapturesFromGalleryResult.Success, pages
	end)
	method("CapturesPages", "GetCurrentPage", function(pages)
		local s, out = pageState[pages], {}
		if s then
			for i = s.first, math.min(s.first + 49, #s.list) do
				table.insert(out, s.list[i])
			end
		end
		return out
	end)
	method("CapturesPages", "AdvanceToNextPageAsync", function(pages)
		local s = pageState[pages]
		if not s or s.first + 50 > #s.list then
			error("No pages to advance to", 2)
		end
		task.wait()
		s.first += 50
		pages.IsFinished = s.first + 50 > #s.list
	end)

	-- Uploads need gallery permission and a capture in the gallery that is eligible,
	-- and videos are limited to 20 a day. headless.captures.upload is the result
	-- (an UploadCaptureResult, or a function of the player and capture), Success by
	-- default, and uploadTime the seconds an upload takes (0 by default).
	local uploads, tokens, nextAsset = {}, {}, 120000000000
	local function startUpload(svc, capture, name)
		local player = me(svc, name)
		if not (typeof(capture) == "Instance" and capture:IsA("Capture")) then
			error(`Unable to cast {shown(capture)} to Capture`, 3)
		end
		local p = playerOf(player)
		local result
		if not granted[player.UserId] then
			result = Enum.UploadCaptureResult.NeedPermission
		elseif not inGallery(player, capture) then
			result = Enum.UploadCaptureResult.CaptureNotInGallery
		elseif ineligible[capture] then
			result = Enum.UploadCaptureResult.IneligibleCapture
		end
		local video = infoOf(capture).kind == Enum.CaptureType.Video
		if not result and video then
			local recent, now = {}, host.clock()
			for _, at in uploads[player.UserId] or {} do
				if now - at < 86400 then
					table.insert(recent, at)
				end
			end
			uploads[player.UserId] = recent
			if #recent >= 20 then
				result = Enum.UploadCaptureResult.UploadQuotaReached
			end
		end
		local entry = { kind = "upload", player = p, capture = capture }
		log(entry)
		if result then
			entry.result = result
			return nil, result
		end
		if video then
			table.insert(uploads[player.UserId], host.clock())
		end
		result = answer("upload", Enum.UploadCaptureResult.Success, p, capture)
		local id = 0
		if result == Enum.UploadCaptureResult.Success then
			nextAsset += 1
			id = nextAsset
		end
		entry.result, entry.assetId = result, id
		return { result = result, assetId = id, done = host.clock() + (fixture().uploadTime or 0) }
	end
	method("CaptureService", "UploadCaptureAsync", function(svc, capture)
		local upload, refused = startUpload(svc, capture, "UploadCaptureAsync")
		task.wait()
		if not upload then
			return refused, 0
		end
		local left = upload.done - host.clock()
		if left > 0 then
			task.wait(left)
		end
		return upload.result, upload.assetId
	end)
	method("CaptureService", "StartUploadCaptureAsync", function(svc, capture)
		local upload, refused = startUpload(svc, capture, "StartUploadCaptureAsync")
		task.wait()
		if not upload then
			return refused, ""
		end
		temp += 1
		local token = `upload{temp}`
		tokens[token] = upload
		return Enum.UploadCaptureResult.Success, token
	end)
	method("CaptureService", "CheckUploadCaptureStatusAsync", function(svc, token)
		me(svc, "CheckUploadCaptureStatusAsync")
		if type(token) ~= "string" then
			error(`Unable to cast {shown(token)} to string`, 2)
		end
		task.wait()
		local upload = tokens[token]
		if not upload then
			return Enum.UploadCaptureResult.UploadFailed, 0
		elseif host.clock() < upload.done then
			return Enum.UploadCaptureResult.UploadPending, 0
		end
		return upload.result, upload.assetId
	end)

	-- The player saves a screenshot with Roblox's own capture UI.
	function headless.saveCapture(player)
		assert(typeof(player) == "Instance" and player:IsA("Player"), "Expected a Player")
		local svc = headless.clientGame(player):GetService("CaptureService")
		local id = tempId()
		host.onClient(player, function()
			fire(svc, "CaptureBegan", Enum.CaptureType.Screenshot)
			fire(svc, "CaptureEnded", Enum.CaptureType.Screenshot)
			fire(svc, "UserCaptureSaved", id)
		end)
		return id
	end
end
