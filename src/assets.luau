-- Free catalog assets, mesh parts and audio search, from local fixtures. Every
-- lookup yields one frame and none reaches the network.
return function(host, env)
	local headless, method = env.headless, host.method
	-- Properties the instance model gives no value, kept here with Roblox's defaults.
	local values = {}
	local function field(key, default, check)
		return {
			function(o)
				local own = values[o]
				local v = own and own[key]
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
		MaxDuration = field("MaxDuration", 0, isNumber),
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
	host.derive("TriangleMeshPart", {
		MeshSize = field("MeshSize", Vector3.zero, function(v)
			return typeof(v) == "Vector3"
		end),
		FluidFidelity = field("FluidFidelity", Enum.FluidFidelity.Automatic, isEnum(Enum.FluidFidelity)),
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
			error("ApplyMesh expects a MeshPart", 2)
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
end
