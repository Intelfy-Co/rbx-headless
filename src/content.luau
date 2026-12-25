-- ContentProvider. PreloadAsync finds the content IDs of the strings and Contents it
-- is given and of the asset properties of the instances and their descendants, and
-- loads each one once per call over one frame. An asset loads when
-- headless.preloaded[id] is true or headless.soundLengths knows it; an
-- AssetFetchStatus there makes it end that way, and any other asset fails. Each
-- DataModel keeps its own statuses, which GetAssetFetchStatus reads, with a
-- changed signal per ID; RequestQueueSize counts the loads in flight, and a failed
-- load fires AssetFetchFailed and logs an error. The encrypted asset keys are kept
-- per ContentProvider; with no session here, a session key is used as it is given.
return function(host, env, signal)
	local method, event, headless = host.method, host.event, env.headless
	local Status = Enum.AssetFetchStatus
	local CONTENT = {
		Decal = { "Texture", "ColorMapContent" },
		Texture = { "Texture", "ColorMapContent" },
		Sound = { "SoundId" },
		AudioPlayer = { "Asset" },
		ImageLabel = { "Image", "ImageContent" },
		ImageButton = { "Image", "ImageContent", "HoverImage", "HoverImageContent", "PressedImage", "PressedImageContent" },
		MeshPart = { "MeshId", "TextureID" },
		SpecialMesh = { "MeshId", "TextureId" },
		FileMesh = { "MeshId", "TextureId" },
		Animation = { "AnimationId" },
		ParticleEmitter = { "Texture" },
		Beam = { "Texture" },
		Trail = { "Texture" },
		Shirt = { "ShirtTemplate" },
		Pants = { "PantsTemplate" },
		ShirtGraphic = { "Graphic" },
		Sky = { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp", "SunTextureId", "MoonTextureId" },
		VideoFrame = { "Video" },
		ImageHandleAdornment = { "Image" },
	}
	local function idOf(v)
		if typeof(v) == "Content" then
			v = v.Uri
		end
		return if type(v) == "string" and v ~= "" then v else nil
	end
	local function collect(list, out, seen)
		local function add(v)
			local id = idOf(v)
			if id and not seen[id] then
				seen[id] = true
				table.insert(out, id)
			end
		end
		local function scan(o)
			for _, key in CONTENT[o.ClassName] or {} do
				local ok, v = pcall(function()
					return o[key]
				end)
				if ok then
					add(v)
				end
			end
		end
		for _, item in list do
			if typeof(item) == "Instance" then
				scan(item)
				for _, d in item:GetDescendants() do
					scan(d)
				end
			else
				add(item)
			end
		end
		return out
	end
	local providers = {}
	local function stateOf(cp)
		local s = providers[cp]
		if not s then
			s = { status = {}, signals = {}, queue = 0, keys = {}, order = {} }
			providers[cp] = s
		end
		return s
	end
	local function setStatus(cp, id, status)
		local s = stateOf(cp)
		if s.status[id] ~= status then
			s.status[id] = status
			if s.signals[id] then
				s.signals[id]:fire(status)
			end
		end
	end
	local function outcome(id)
		local fixture = (headless.preloaded or {})[id]
		if typeof(fixture) == "EnumItem" and fixture.EnumType == Status then
			return fixture
		elseif fixture == true or host.soundLength(id) ~= nil then
			return Status.Success
		end
		host.limit("unavailableContent")
		return Status.Failure
	end
	method("ContentProvider", "PreloadAsync", function(cp, list, callback)
		if type(list) ~= "table" then
			error(`Unable to cast {typeof(list)} to Array`, 2)
		elseif callback ~= nil and type(callback) ~= "function" then
			error(`Unable to cast {typeof(callback)} to function`, 2)
		end
		local ids = collect(list, {}, {})
		local s = stateOf(cp)
		for _, id in ids do
			setStatus(cp, id, Status.Loading)
		end
		s.queue += #ids
		env.task.wait()
		s.queue -= #ids
		local dm = cp:FindFirstAncestorOfClass("DataModel") or game
		for _, id in ids do
			local status = outcome(id)
			setStatus(cp, id, status)
			if status ~= Status.Success then
				event(cp, "AssetFetchFailed"):fire(id)
				host.logError(dm, `Failed to load asset {id}: {status.Name}`)
			end
			if callback then
				callback(id, status)
			end
		end
	end)
	method("ContentProvider", "GetAssetFetchStatus", function(cp, id)
		local key = idOf(id) or error(`Unable to cast {typeof(id)} to ContentId`, 2)
		return stateOf(cp).status[key] or Status.None
	end)
	method("ContentProvider", "GetAssetFetchStatusChangedSignal", function(cp, id)
		local key = idOf(id) or error(`Unable to cast {typeof(id)} to ContentId`, 2)
		local s = stateOf(cp)
		s.signals[key] = s.signals[key] or signal()
		return s.signals[key]
	end)
	host.property("ContentProvider", "AssetFetchFailed", function(cp)
		return event(cp, "AssetFetchFailed")
	end)
	function host.contentQueue(cp)
		return stateOf(cp).queue
	end
	host.derive("ContentProvider", {
		BaseUrl = {
			function()
				return "https://www.roblox.com/"
			end,
		},
	})
	-- An asset ID is rbxassetid://<n> or a roblox.com asset URL with ?id=<n>.
	local function assetId(v, n, name)
		local id = idOf(v)
		if not id or not (id:match("^rbxassetid://%d+$") or id:match("roblox%.com/asset/%?id=%d+$")) then
			error(`invalid argument #{n} to '{name}' (not a valid asset ID: {tostring(v)})`, 3)
		end
		return id
	end
	local function keyArg(v, n, name)
		if type(v) ~= "string" then
			error(`invalid argument #{n} to '{name}' (string expected, got {typeof(v)})`, 3)
		end
		return v
	end
	local function register(cp, id, key)
		local s = stateOf(cp)
		if s.keys[id] == nil then
			table.insert(s.order, id)
		end
		s.keys[id] = key
	end
	method("ContentProvider", "RegisterEncryptedAsset", function(cp, id, key)
		register(cp, assetId(id, 1, "RegisterEncryptedAsset"), keyArg(key, 2, "RegisterEncryptedAsset"))
	end)
	method("ContentProvider", "RegisterSessionEncryptedAsset", function(cp, id, key)
		register(cp, assetId(id, 1, "RegisterSessionEncryptedAsset"), keyArg(key, 2, "RegisterSessionEncryptedAsset"))
	end)
	method("ContentProvider", "UnregisterEncryptedAsset", function(cp, id)
		local s, key = stateOf(cp), assetId(id, 1, "UnregisterEncryptedAsset")
		if s.keys[key] ~= nil then
			s.keys[key] = nil
			table.remove(s.order, table.find(s.order, key))
		end
	end)
	method("ContentProvider", "ListEncryptedAssets", function(cp)
		return table.clone(stateOf(cp).order)
	end)
	method("ContentProvider", "RegisterDefaultEncryptionKey", function(cp, key)
		stateOf(cp).default = keyArg(key, 1, "RegisterDefaultEncryptionKey")
	end)
	method("ContentProvider", "RegisterDefaultSessionKey", function(cp, key)
		stateOf(cp).default = keyArg(key, 1, "RegisterDefaultSessionKey")
	end)
	method("ContentProvider", "UnregisterDefaultEncryptionKey", function(cp)
		stateOf(cp).default = nil
	end)
end
