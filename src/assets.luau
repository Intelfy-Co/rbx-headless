-- Free catalog assets, mesh parts and audio search, from local fixtures. Every
-- lookup yields one frame and none reaches the network.
return function(host, env)
	local headless, method = env.headless, host.method
	-- Properties the instance model gives no value, kept here with Roblox's defaults.
	local values = {}
	-- What a part holds itself goes along with its clones.
	local function field(key, default, check, held)
		return {
			function(o)
				local own, v = values[o], nil
				if held then
					local ok, got = pcall(host.rawGet, o, key)
					v = if ok then got else nil
				else
					v = own and own[key]
				end
				if v == nil then
					return default
				end
				return v
			end,
			function(o, v)
				if not check(v) then
					local kind = if typeof(default) == "EnumItem" then tostring(default.EnumType) else typeof(default)
					error(`Unable to assign property {key}. {kind} expected, got {typeof(v)}`, 0)
				end
				if held then
					host.rawSet(o, key, v)
					return true
				end
				values[o] = values[o] or {}
				values[o][key] = if type(default) == "number" then math.floor(v) else v
				return true
			end,
		}
	end
	local function isString(v)
		return type(v) == "string"
	end
	local function isNumber(v)
		return type(v) == "number"
	end
	local function isEnum(kind)
		return function(v)
			return typeof(v) == "EnumItem" and v.EnumType == kind
		end
	end
	local audioFields = {
		Album = field("Album", "", isString),
		Artist = field("Artist", "", isString),
		AudioSubType = field("AudioSubType", Enum.AudioSubType.Music, isEnum(Enum.AudioSubType)),
		MaxDuration = field("MaxDuration", 2147483647, isNumber),
		MinDuration = field("MinDuration", 0, isNumber),
		MaxPageSize = field("MaxPageSize", 0, isNumber),
		SearchKeyword = field("SearchKeyword", "", isString),
		SortType = field("SortType", Enum.AudioSortType.Relevance, isEnum(Enum.AudioSortType)),
		Tag = field("Tag", "", isString),
		Title = field("Title", "", isString),
	}
	-- AudioSubtype is the older spelling of AudioSubType.
	audioFields.AudioSubtype = {
		function(o)
			return audioFields.AudioSubType[1](o)
		end,
		function(o, v)
			return audioFields.AudioSubType[2](o, v)
		end,
	}
	host.derive("AudioSearchParams", audioFields)
	host.derive("PartOperation", {
		MeshSize = field("MeshSize", Vector3.one, function(v)
			return typeof(v) == "Vector3"
		end, true),
	})
	host.derive("TriangleMeshPart", {
		MeshSize = field("MeshSize", Vector3.zero, function(v)
			return typeof(v) == "Vector3"
		end, true),
		FluidFidelity = field("FluidFidelity", Enum.FluidFidelity.Automatic, isEnum(Enum.FluidFidelity), true),
	})

	-- headless.freeModels and headless.freeDecals list {Name, AssetId,
	-- AssetVersionId, CreatorName}. A search matches names containing its text,
	-- ignoring case, and pages hold 21 results from page 0.
	local function free(list, search, page, name)
		if type(search) ~= "string" then
			error(`invalid argument #1 to '{name}' (string expected, got {typeof(search)})`, 3)
		elseif type(page) ~= "number" then
			error(`invalid argument #2 to '{name}' (number expected, got {typeof(page)})`, 3)
		end
		env.task.wait()
		local found = {}
		for _, asset in list or {} do
			if search == "" or string.find(string.lower(asset.Name or ""), string.lower(search), 1, true) then
				table.insert(found, asset)
			end
		end
		page = math.max(0, math.floor(page))
		local results = {}
		for i = page * 21 + 1, math.min(#found, page * 21 + 21) do
			local asset = found[i]
			table.insert(results, {
				Name = asset.Name or "",
				AssetId = asset.AssetId or 0,
				AssetVersionId = asset.AssetVersionId or 0,
				CreatorName = asset.CreatorName or "",
			})
		end
		return { { CurrentStartIndex = page * 21 + 1, TotalCount = 21, Results = results } }
	end
	method("InsertService", "GetFreeModelsAsync", function(_, search, page)
		return free(headless.freeModels, search, page, "GetFreeModelsAsync")
	end)
	method("InsertService", "GetFreeDecalsAsync", function(_, search, page)
		return free(headless.freeDecals, search, page, "GetFreeDecalsAsync")
	end)

	-- headless.meshes[meshId] = {MeshSize} describes a mesh asset, keyed by its
	-- content ID or the asset number in it. The part is as big as the mesh.
	local function meshPart(uri, collision, render, fluid)
		env.task.wait()
		local meshes = headless.meshes or {}
		local mesh = meshes[uri] or meshes[tonumber(string.match(uri, "(%d+)$") or "")]
		if not mesh then
			host.limit("missingAsset")
			headless.missingAssets[uri] = true
			error("Failed to load mesh " .. uri, 3)
		end
		local part = Instance.new("MeshPart")
		part.MeshContent = Content.fromUri(uri)
		local size = mesh.MeshSize or Vector3.one
		part.MeshSize = size
		part.Size = size
		part.CollisionFidelity = collision or Enum.CollisionFidelity.Default
		part.RenderFidelity = render or Enum.RenderFidelity.Automatic
		part.FluidFidelity = fluid or Enum.FluidFidelity.Automatic
		return part
	end
	local function enum(v, kind, what)
		if v ~= nil and (typeof(v) ~= "EnumItem" or v.EnumType ~= kind) then
			error(`{what} must be a {tostring(kind)}, got {typeof(v)}`, 3)
		end
		return v
	end
	method("InsertService", "CreateMeshPartAsync", function(_, meshId, collision, render)
		if type(meshId) ~= "string" then
			error(`Unable to cast {typeof(meshId)} to Content`, 2)
		end
		return meshPart(
			meshId,
			enum(collision, Enum.CollisionFidelity, "collisionFidelity"),
			enum(render, Enum.RenderFidelity, "renderFidelity")
		)
	end)
	-- Content from an EditableMesh makes a part as big as the mesh's bounds.
	method("AssetService", "CreateMeshPartAsync", function(_, content, options)
		if typeof(content) ~= "Content" then
			error(`Unable to cast {typeof(content)} to Content`, 2)
		elseif options ~= nil and type(options) ~= "table" then
			error(`Unable to cast {typeof(options)} to Dictionary`, 2)
		end
		options = options or {}
		if content.SourceType == Enum.ContentSourceType.Object then
			local mesh = host.meshFromContent(content)
			if not mesh then
				error("CreateMeshPartAsync needs an EditableMesh", 2)
			end
			env.task.wait()
			local part = Instance.new("MeshPart")
			part.MeshContent = content
			host.linkMesh(part, mesh)
			local size = mesh:GetSize():Max(Vector3.one * 0.001)
			part.MeshSize = size
			part.Size = size
			part.CollisionFidelity = enum(options.CollisionFidelity, Enum.CollisionFidelity, "CollisionFidelity") or Enum.CollisionFidelity.Default
			part.RenderFidelity = enum(options.RenderFidelity, Enum.RenderFidelity, "RenderFidelity") or Enum.RenderFidelity.Automatic
			part.FluidFidelity = enum(options.FluidFidelity, Enum.FluidFidelity, "FluidFidelity") or Enum.FluidFidelity.Automatic
			return part
		elseif content.SourceType ~= Enum.ContentSourceType.Uri then
			error("CreateMeshPartAsync needs Content", 2)
		end
		return meshPart(
			content.Uri,
			enum(options.CollisionFidelity, Enum.CollisionFidelity, "CollisionFidelity"),
			enum(options.RenderFidelity, Enum.RenderFidelity, "RenderFidelity"),
			enum(options.FluidFidelity, Enum.FluidFidelity, "FluidFidelity")
		)
	end)
	method("MeshPart", "ApplyMesh", function(part, source)
		if typeof(source) ~= "Instance" or not source:IsA("MeshPart") then
			error("ApplyMesh requires an MeshPart object", 0)
		end
		part.MeshContent = source.MeshContent
		host.linkMesh(part, host.meshFromContent(source.MeshContent))
		part.TextureContent = source.TextureContent
		part.RenderFidelity = source.RenderFidelity
		part.CollisionFidelity = source.CollisionFidelity
		part.FluidFidelity = source.FluidFidelity
		part.MeshSize = source.MeshSize
	end)

	-- The asset from headless.assets, as InsertService:LoadAsset finds it, in a
	-- Model that is sandboxed and has no script capabilities.
	method("AssetService", "LoadAssetAsync", function(_, id)
		if type(id) ~= "number" or id % 1 ~= 0 then
			error(`Unable to cast {typeof(id)} to int64`, 2)
		end
		env.task.wait()
		local ok, model = pcall(game:GetService("InsertService").LoadAsset, game:GetService("InsertService"), id)
		if not ok then
			error(model, 2)
		end
		model.Sandboxed = true
		model.Capabilities = env.SecurityCapabilities.new()
		return model
	end)

	-- Audio comes from headless.audio[id] = {Title, Artist, Album, Duration,
	-- AudioType, Tags, Description}. Exact fields must match exactly, the keyword
	-- matches the title, artist, description or a tag ignoring case, and results
	-- come in ID order. Empty fields are left out of each result.
	method("AssetService", "SearchAudioAsync", function(_, params)
		if typeof(params) ~= "Instance" or not params:IsA("AudioSearchParams") then
			error("SearchAudioAsync expects an AudioSearchParams", 2)
		end
		env.task.wait()
		local keyword = string.lower(params.SearchKeyword)
		local ids = {}
		for id in headless.audio or {} do
			table.insert(ids, id)
		end
		table.sort(ids)
		local list = {}
		for _, id in ids do
			local audio = headless.audio[id]
			local tags = audio.Tags or {}
			local text = string.lower(
				(audio.Title or "") .. "\n" .. (audio.Artist or "") .. "\n" .. (audio.Description or "") .. "\n" .. table.concat(tags, "\n")
			)
			local duration = audio.Duration or 0
			local ok = (keyword == "" or string.find(text, keyword, 1, true) ~= nil)
				and (params.Title == "" or audio.Title == params.Title)
				and (params.Artist == "" or audio.Artist == params.Artist)
				and (params.Album == "" or audio.Album == params.Album)
				and (params.Tag == "" or table.find(tags, params.Tag) ~= nil)
				and (audio.AudioType or "Music") == params.AudioSubType.Name
				and duration >= params.MinDuration
				and (params.MaxDuration <= 0 or duration <= params.MaxDuration)
			if ok then
				local entry = { Id = id, Duration = duration, AudioType = audio.AudioType or "Music", Tags = table.clone(tags) }
				for _, key in { "Title", "Artist", "Album", "Description" } do
					if audio[key] and audio[key] ~= "" then
						entry[key] = audio[key]
					end
				end
				entry.IsEndorsed = audio.IsEndorsed == true
				table.insert(list, entry)
			end
		end
		local size = params.MaxPageSize
		size = if size <= 0 then 30 else math.min(size, 100)
		return host.standardPages(list, size)
	end)
	-- Uploads never reach Roblox. Each new asset is appended to
	-- headless.createdAssets as {AssetId, AssetType, Name, Description,
	-- CreatorId, CreatorType, IsPackage, Version}, and a model, mesh or image
	-- becomes the fixture that loads it back. headless.uploadResult, a
	-- CreateAssetResult, makes uploads fail.
	headless.createdAssets, headless.createdPlaces, headless.savedPlaces = {}, {}, {}
	local nextAsset, nextPlace = 100000000000, 90000000000
	local versions, kinds = {}, {}
	local T = Enum.AssetType
	local function assetType(v, n, name)
		if typeof(v) ~= "EnumItem" or v.EnumType ~= T then
			error(`invalid argument #{n} to '{name}' (AssetType expected, got {typeof(v)})`, 3)
		end
		return v
	end
	local function editable(o)
		return typeof(o) == "Instance" and (o.ClassName == "EditableImage" or o.ClassName == "EditableMesh")
	end
	-- Returns the fixture the uploaded object becomes, or errors for a pair of
	-- object and type that Roblox does not take.
	local function snapshot(object, kind, name, audio)
		if (kind == T.Model or kind == T.Plugin) and typeof(object) == "Instance" and not editable(object) then
			return "assets", object:Clone()
		elseif kind == T.Mesh and host.meshFixture(object) then
			local fixture = host.meshFixture(object)
			if #fixture.Faces == 0 then
				error(`{name} needs an EditableMesh with faces`, 3)
			end
			return "meshes", fixture
		elseif kind == T.Image and host.imageFixture(object) then
			return "images", host.imageFixture(object)
		elseif audio and kind == T.Audio and typeof(object) == "Instance" and object.ClassName == "AudioTextToSpeech" then
			return nil, nil
		end
		error(`{name} cannot upload {typeof(object)} as {kind.Name}`, 3)
	end
	local function store(folder, id, fixture)
		if folder then
			headless[folder] = headless[folder] or {}
			headless[folder][id] = fixture
		end
	end
	local function params(v, n, name)
		if v ~= nil and type(v) ~= "table" then
			error(`invalid argument #{n} to '{name}' (Dictionary expected, got {typeof(v)})`, 3)
		end
		return v or {}
	end
	local function failed()
		local result = headless.uploadResult
		if typeof(result) == "EnumItem" and result.EnumType == Enum.CreateAssetResult and result ~= Enum.CreateAssetResult.Success then
			return result
		end
		return nil
	end
	method("AssetService", "CreateAssetAsync", function(_, object, kind, request)
		assetType(kind, 2, "CreateAssetAsync")
		request = params(request, 3, "CreateAssetAsync")
		local folder, fixture = snapshot(object, kind, "CreateAssetAsync", true)
		env.task.wait()
		local bad = failed()
		if bad then
			return bad, `CreateAssetAsync failed: {bad.Name}`
		end
		nextAsset += 1
		local id = nextAsset
		store(folder, id, fixture)
		versions[id], kinds[id] = 1, kind
		table.insert(headless.createdAssets, {
			AssetId = id,
			AssetType = kind,
			Name = request.Name or object.Name,
			Description = request.Description or "Created with AssetService:CreateAssetAsync",
			CreatorId = request.CreatorId or game.CreatorId,
			CreatorType = request.CreatorType or Enum.AssetCreatorType.User,
			IsPackage = if kind == T.Model then request.IsPackage ~= false else nil,
			Version = 1,
		})
		return Enum.CreateAssetResult.Success, id
	end)
	-- A new version of an asset made in the session must keep its type. Other
	-- assets count as having one version already.
	method("AssetService", "CreateAssetVersionAsync", function(_, object, kind, id, request)
		assetType(kind, 2, "CreateAssetVersionAsync")
		if type(id) ~= "number" or id % 1 ~= 0 or id <= 0 then
			error(`invalid argument #3 to 'CreateAssetVersionAsync' (int64 expected, got {typeof(id)})`, 2)
		end
		request = params(request, 4, "CreateAssetVersionAsync")
		local folder, fixture = snapshot(object, kind, "CreateAssetVersionAsync", false)
		env.task.wait()
		local bad = failed()
		if bad then
			return bad, `CreateAssetVersionAsync failed: {bad.Name}`
		elseif kinds[id] and kinds[id] ~= kind then
			return Enum.CreateAssetResult.PermissionDenied, `Asset {id} is not a {kind.Name}`
		end
		versions[id] = (versions[id] or 1) + 1
		store(folder, id, fixture)
		table.insert(headless.createdAssets, {
			AssetId = id,
			AssetType = kind,
			Name = request.Name or object.Name,
			Description = request.Description or "Created with AssetService:CreateAssetAsync",
			CreatorId = request.CreatorId or game.CreatorId,
			CreatorType = request.CreatorType or Enum.AssetCreatorType.User,
			IsPackage = if kind == T.Model then request.IsPackage ~= false else nil,
			Version = versions[id],
		})
		return Enum.CreateAssetResult.Success, versions[id]
	end)
	-- Experiences cannot publish platform content: after its argument checks the
	-- call raises the UnsupportedContext structured error.
	method("AssetService", "CreatePlatformContentAsync", function(_, object, kind, options)
		if object == nil then
			error("invalid argument #1 to 'CreatePlatformContentAsync' (Object expected, got nil)", 2)
		end
		assetType(kind, 2, "CreatePlatformContentAsync")
		params(options, 3, "CreatePlatformContentAsync")
		error({
			Code = "UnsupportedContext",
			Message = "CreatePlatformContentAsync only runs in Studio's Edit or Standalone mode or in Open Cloud Luau tasks",
		}, 0)
	end)

	local function onServer(service, name)
		local root = service:FindFirstAncestorOfClass("DataModel")
		if root and root ~= game then
			error(`{name} can only be called from the server`, 3)
		end
	end
	local function str(v, n, name)
		if type(v) ~= "string" then
			error(`invalid argument #{n} to '{name}' (string expected, got {typeof(v)})`, 3)
		end
		return v
	end
	local function int(v, n, name)
		if type(v) ~= "number" or v % 1 ~= 0 then
			error(`invalid argument #{n} to '{name}' (int64 expected, got {typeof(v)})`, 3)
		end
		return v
	end
	-- Places copy any template and are appended to headless.createdPlaces as
	-- {PlaceId, Name, Description, TemplatePlaceId}.
	local created = {}
	method("AssetService", "CreatePlaceAsync", function(service, name, template, description)
		onServer(service, "CreatePlaceAsync")
		str(name, 1, "CreatePlaceAsync")
		int(template, 2, "CreatePlaceAsync")
		str(description, 3, "CreatePlaceAsync")
		env.task.wait()
		nextPlace += 1
		created[nextPlace] = true
		table.insert(headless.createdPlaces, { PlaceId = nextPlace, Name = name, Description = description, TemplatePlaceId = template })
		return nextPlace
	end)
	method("AssetService", "CreatePlaceInPlayerInventoryAsync", function()
		error("CreatePlaceInPlayerInventoryAsync was removed and no longer works", 2)
	end)
	-- Saving works over a place made by CreatePlaceAsync, or this place when
	-- headless.savePlaceEnabled is true, and appends {PlaceId,
	-- SaveWithoutPublish} to headless.savedPlaces.
	method("AssetService", "SavePlaceAsync", function(service, request)
		onServer(service, "SavePlaceAsync")
		request = params(request, 1, "SavePlaceAsync")
		local id = request.PlaceId or game.PlaceId
		int(id, 1, "SavePlaceAsync")
		env.task.wait()
		if not created[id] and not (id == game.PlaceId and headless.savePlaceEnabled == true) then
			error(`SavePlaceAsync is not enabled for place {id}`, 2)
		end
		table.insert(headless.savedPlaces, { PlaceId = id, SaveWithoutPublish = request.SaveWithoutPublish == true })
	end)

	-- The oldest way to save a place, of which nothing is left but a refusal unless
	-- headless.savePlaceEnabled is true.
	method("DataModel", "SavePlace", function(_, filter)
		if filter ~= nil and not (typeof(filter) == "EnumItem" and filter.EnumType == Enum.SaveFilter) then
			error(`Unable to cast {host.castName(filter)} to SaveFilter`, 0)
		elseif game.PlaceId == 0 or headless.savePlaceEnabled ~= true then
			error("Game:SavePlace placeID is not valid!", 0)
		end
		table.insert(headless.savedPlaces, { PlaceId = game.PlaceId, SaveWithoutPublish = false })
		return true
	end)

	-- Finds which asset an old upload became, on Roblox's servers, which a run has not.
	method("AssetService", "GetCreatorAssetID", function(_, id)
		if id <= 0 then
			error("creationID is not a valid number (should be a positive integer)", 0)
		end
		env.task.wait()
		error("AssetService:GetCreatorAssetID error: HTTP unknown error (HttpError: DnsResolve)", 0)
	end)

	-- Texture maps from EditableImages, by the four names Studio knew on 2026-12-25. What
	-- it makes of good ones is not documented and was not tried, as it may upload an asset.
	local MAPS = { "TextureContent", "NormalMapContent", "MetalnessMapContent", "RoughnessMapContent" }
	method("AssetService", "CreateTextureAsync", function(_, maps)
		if type(maps) == "table" and #maps > 0 then
			error("Unable to cast Array to Dictionary", 0)
		end
		local any = false
		for key, content in maps do
			if not table.find(MAPS, key) then
				env.warn(`AssetService:CreateTextureAsync: Unknown content parameter: {key}`)
				continue
			end
			local image = typeof(content) == "Content" and content.Object
			if not (image and image.ClassName == "EditableImage") then
				error(`AssetService:CreateTextureAsync: {key} value should be an EditableImage Content`, 0)
			end
			any = true
		end
		if not any then
			error("AssetService:CreateTextureAsync: No Content Maps provided", 0)
		end
		env.task.wait()
		if headless.textureContent == nil then
			error("AssetService:CreateTextureAsync: set headless.textureContent to the Content it should return", 0)
		end
		return headless.textureContent
	end)

	-- DataModel content is an opaque copy in Roblox. Here it is Content from a
	-- copy of the mesh or image, so it loads and displays the same way.
	method("AssetService", "CreateDataModelContentAsync", function(_, content, options)
		if typeof(content) ~= "Content" then
			error(`Unable to cast {typeof(content)} to Content`, 2)
		end
		params(options, 2, "CreateDataModelContentAsync")
		local object = content.Object or host.meshFromContent(content)
		local copy = object and (host.copyMesh(object) or host.copyImage(object))
		if not copy then
			error("CreateDataModelContentAsync needs Content wrapping an EditableMesh or EditableImage", 2)
		end
		env.task.wait()
		return Enum.CreateContentResult.Success, Content.fromObject(copy)
	end)
	local function images(content, keys, name, editableOnly)
		if type(content) ~= "table" then
			error(`Unable to cast {typeof(content)} to Dictionary`, 3)
		end
		local maps = {}
		for key, value in content do
			if not table.find(keys, key) then
				warn(`{name} ignores unknown key {tostring(key)}`)
			elseif typeof(value) ~= "Content" then
				error(`{name}'s {key} must be Content, got {typeof(value)}`, 3)
			elseif editableOnly and not (value.Object and host.imageFixture(value.Object)) then
				error(`{name}'s {key} must be Content containing an EditableImage`, 3)
			else
				maps[key] = value
			end
		end
		return maps
	end
	method("AssetService", "CreateDecalAsync", function(_, content)
		local maps = images(content, { "TextureContent", "NormalMapContent", "MetalnessMapContent", "RoughnessMapContent" }, "CreateDecalAsync", true)
		if next(maps) == nil then
			error("CreateDecalAsync needs at least one map", 2)
		end
		env.task.wait()
		local decal = Instance.new("Decal")
		for key, value in maps do
			decal[key] = value
		end
		return decal
	end)
	method("AssetService", "CreateSurfaceAppearanceAsync", function(_, content)
		local maps = images(content, { "ColorMap", "MetalnessMap", "NormalMap", "RoughnessMap", "EmissiveMask" }, "CreateSurfaceAppearanceAsync", false)
		if next(maps) == nil then
			error("AssetService:CreateSurfaceAppearance: No Content Maps provided", 2)
		end
		env.task.wait()
		local appearance = Instance.new("SurfaceAppearance")
		for key, value in maps do
			appearance[key .. "Content"] = value
		end
		return appearance
	end)

	-- Prompts shown to a player are appended to headless.createPrompts as
	-- {Player, Object, AssetType}. headless.createContent decides the answer:
	-- true publishes, a PromptCreatePlatformContentResult fails with it, a
	-- function (player, object) returns either, and nil means the player gave no
	-- input.
	headless.createPrompts = {}
	method("AssetService", "PromptCreatePlatformContentAsync", function(service, player, object, kind)
		onServer(service, "PromptCreatePlatformContentAsync")
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error(`invalid argument #1 to 'PromptCreatePlatformContentAsync' (Player expected, got {typeof(player)})`, 2)
		end
		assetType(kind, 3, "PromptCreatePlatformContentAsync")
		if kind ~= T.Image or not host.imageFixture(object) then
			error("PromptCreatePlatformContentAsync takes only an EditableImage as AssetType.Image", 2)
		end
		table.insert(headless.createPrompts, { Player = player, Object = object, AssetType = kind })
		local fixture = host.imageFixture(object)
		env.task.wait()
		local answer = headless.createContent
		if type(answer) == "function" then
			answer = answer(player, object)
		end
		local R = Enum.PromptCreatePlatformContentResult
		if answer == true or answer == R.Success then
			nextAsset += 1
			store("images", nextAsset, fixture)
			versions[nextAsset], kinds[nextAsset] = 1, T.Image
			table.insert(headless.createdAssets, {
				AssetId = nextAsset,
				AssetType = T.Image,
				Name = object.Name,
				Description = "",
				CreatorId = player.UserId,
				CreatorType = Enum.AssetCreatorType.User,
				Version = 1,
			})
			return R.Success, nextAsset
		elseif typeof(answer) == "EnumItem" and answer.EnumType == R then
			return answer, nil
		end
		return R.NoUserInput, nil
	end)
	-- headless.videoAnimations[userId] decides a video import: an AnimationClip
	-- imports a copy of it, an AnimationClipFromVideoStatus fails with it, and
	-- nil means the player cancelled. An import reports Initializing, Pending and
	-- Processing to the callback, a frame apart.
	headless.videoImportPrompts = {}
	method("AssetService", "PromptImportAnimationClipFromVideoAsync", function(service, player, progress)
		onServer(service, "PromptImportAnimationClipFromVideoAsync")
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error(`invalid argument #1 to 'PromptImportAnimationClipFromVideoAsync' (Player expected, got {typeof(player)})`, 2)
		elseif type(progress) ~= "function" then
			error(`invalid argument #2 to 'PromptImportAnimationClipFromVideoAsync' (function expected, got {typeof(progress)})`, 2)
		end
		table.insert(headless.videoImportPrompts, player)
		env.task.wait()
		local S = Enum.AnimationClipFromVideoStatus
		local answer = (headless.videoAnimations or {})[player.UserId]
		if answer == nil or answer == S.Cancelled then
			return S.Cancelled, nil
		end
		for _, status in { S.Initializing, S.Pending, S.Processing } do
			progress(status)
			env.task.wait()
		end
		if typeof(answer) == "Instance" and answer:IsA("AnimationClip") then
			return S.Success, answer:Clone()
		elseif typeof(answer) == "EnumItem" and answer.EnumType == S and answer ~= S.Success then
			return answer, nil
		end
		return S.ErrorGeneric, nil
	end)
end
