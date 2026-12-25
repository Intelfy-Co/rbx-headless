-- PackageLinks in saved places, the network objects that stand for a connection, and
-- calls that look up a pass or an asset's version. All follow Studio's answers on
-- 2026-12-22.
return function(host, env)
	local method, headless = host.method, env.headless
	local raw = host.rawGet

	---- Package links
	-- A link holds the package's asset ID and version under their saved names.
	local function id(link)
		-- The place loader files both saved forms of the ID under this name.
		return host.savedValue(link, "PackageContent") or ""
	end
	host.derive("PackageLink", {
		PackageId = {
			function(link)
				return id(link)
			end,
		},
		PackageContent = {
			function(link)
				local uri = id(link)
				return if uri == "" then Content.none else Content.fromUri(uri)
			end,
		},
		VersionNumber = {
			function(link)
				return host.savedValue(link, "VersionIdSerialize") or 0
			end,
		},
		DefaultName = {
			function(link)
				return raw(link, "DefaultName") or ""
			end,
			function()
				error("The current thread cannot write 'DefaultName' (lacking capability NotAccessible)", 0)
			end,
		},
		SerializedDefaultAttributes = {
			function()
				error("Unable to get property SerializedDefaultAttributes, type BinaryString", 0)
			end,
			function()
				error("The current thread cannot write 'SerializedDefaultAttributes' (lacking capability NotAccessible)", 0)
			end,
		},
	})
	host.wrapIndex(game, function(index)
		return function(o, key)
			if key == "Clone" and raw(o, "ClassName") == "PackageLink" then
				return function(link)
					error(`{link:GetFullName()} cannot be cloned`, 0)
				end
			end
			return index(o, key)
		end
	end)

	---- Connections
	-- The server has a ServerReplicator for each player, and a client one
	-- ClientReplicator for its own.
	local ends = {}
	local function connect(service, class, player)
		local o = Instance.new(class)
		o.Name = class
		ends[o] = player
		o.Parent = service
		return o
	end
	local servers = {}
	function host.connected(player)
		servers[player] = connect(game:GetService("NetworkServer"), "ServerReplicator", player)
	end
	for _, player in game:GetService("Players"):GetPlayers() do
		host.connected(player)
	end
	function host.disconnected(player)
		local o = servers[player]
		if o then
			servers[player] = nil
			o:Destroy()
		end
	end
	function host.clientConnected(root, player)
		connect(root:GetService("NetworkClient"), "ClientReplicator", player)
	end
	method("NetworkReplicator", "GetPlayer", function(o)
		return ends[o]
	end)

	---- Lookups, which yield one frame
	-- A pass in headless.ownedGamePasses is owned and active.
	method("MarketplaceService", "GetPassOwnershipAsync", function(_, player, pass)
		if player == nil or pass == nil then
			error(`Argument {if player == nil then 1 else 2} missing or nil`, 0)
		elseif typeof(player) ~= "Instance" or not player:IsA("Player") then
			error("Unable to cast value to Object", 0)
		elseif type(pass) ~= "number" then
			error(`Unable to cast {env.typeof(pass)} to int64`, 0)
		end
		env.task.wait()
		local owned = (headless.ownedGamePasses[player.UserId] or {})[pass] == true
		return { Owned = owned, Active = owned }
	end)
	-- The newest version in headless.assetVersions[assetId], counted from 1. A URI that
	-- is no asset ID comes back as it is.
	method("AssetService", "GetLatestVersionUriAsync", function(_, content)
		if type(content) == "string" then
			content = Content.fromUri(content)
		elseif content == nil then
			error("Argument 1 missing or nil", 0)
		elseif typeof(content) ~= "Content" then
			error(`Unable to cast {if type(content) == "number" then "double" else env.typeof(content)} to Content`, 0)
		end
		env.task.wait()
		local asset = content.Uri and string.match(content.Uri, "^rbxassetid://(%d+)$")
		if not asset then
			return content
		end
		local versions = headless.assetVersions or {}
		local list = versions[tonumber(asset)] or versions[asset]
		if not list or not list[1] then
			host.limit("missingAsset")
			error("AssetService:GetLatestVersionUriAsync request failed: HTTP 404", 0)
		end
		return Content.fromUri(`rbxassetid://{asset}&version={#list}`)
	end)
end
