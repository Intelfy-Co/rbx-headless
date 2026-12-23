-- Cages: BaseWrap's world frames, WrapDeformer and the avatar previews that follow
-- it. A WrapDeformer moves its MeshPart's geometry by the gap between its cage and
-- its sibling WrapTarget's, vertices paired by equal UVs, as Roblox documents. How
-- Roblox spreads the gap between cage vertices is not documented; here each point
-- moves as the nearest point of the WrapTarget's cage does.
return function(host, env)
	local method = host.method

	-- In world space from the parent part's CFrame, or as they are without one.
	-- Read-only, as in Studio.
	local world = {}
	for _, key in { "CageOrigin", "ImportOrigin" } do
		world[key .. "World"] = {
			function(o)
				local parent, origin = o.Parent, o[key]
				return if parent and parent:IsA("BasePart") then parent.CFrame * origin else origin
			end,
		}
	end
	host.derive("BaseWrap", world)

	-- Content read back from an instance has lost its Object, so each EditableMesh a
	-- cage property was given is remembered by the content that reads back for it,
	-- which clones share.
	local raw, linked = host.rawGet, {}
	local OBJECT = Enum.ContentSourceType.Object
	for class, key in { BaseWrap = "CageMeshContent", WrapTextureTransfer = "ReferenceCageMeshContent" } do
		local given = {}
		host.derive(class, {
			[key] = {
				function(o)
					local v = raw(o, key)
					if v.SourceType == OBJECT then
						for _, link in linked do
							if link.reads == v then
								return link.content
							end
						end
					end
					return v
				end,
				function(o, v)
					given[o] = if typeof(v) == "Content" and v.SourceType == OBJECT then v else nil
					return nil
				end,
			},
		})
		local after = host.afterWrite[key]
		host.afterWrite[key] = function(o, ...)
			if after then
				after(o, ...)
			end
			if given[o] then
				table.insert(linked, { reads = raw(o, key), content = given[o] })
				given[o] = nil
			end
		end
	end

	local function corner(t, k)
		return Vector3.new(t[k * 3 - 2], t[k * 3 - 1], t[k * 3])
	end
	local function hasCage(o)
		return o.CageMeshId ~= "" or o.CageMeshContent.SourceType ~= Enum.ContentSourceType.None
	end
	local function meshScale(part)
		local size, mesh = part.Size, part.MeshSize
		if mesh.X <= 0 or mesh.Y <= 0 or mesh.Z <= 0 then
			return Vector3.one
		end
		return size / mesh
	end
	-- The function that moves a point of the mesh, from the cages as they are now.
	local function field(d, fail, outside)
		local part = d.Parent
		local target = part
			and part:IsA("MeshPart")
			and (part:FindFirstChildOfClass("WrapTarget") or part:FindFirstChildOfClass("WrapLayer"))
		if not target then
			fail("WrapDeformer has no WrapTarget. Must be parented to a MeshPart with a WrapTarget or WrapLayer.")
		elseif not hasCage(d) then
			fail("WrapDeformer has no cage mesh set.")
		elseif not d:FindFirstAncestorOfClass("DataModel") then
			fail(outside)
		end
		local function cage(o)
			local ok, tris = pcall(host.wrapSurface, o.CageMeshContent, o.CageMeshId, "cage", o.CageOrigin)
			if not ok then
				fail("Failed to fetch assets")
			end
			return tris
		end
		local function key(uv)
			return string.format("%.5f,%.5f", uv.X, uv.Y)
		end
		local moved, paired = {}, {}
		for _, t in cage(d) do
			for k = 1, 3 do
				moved[key(t.uv[k])] = corner(t, k)
			end
		end
		for _, t in cage(target) do
			local gaps = {}
			for k = 1, 3 do
				local to = moved[key(t.uv[k])]
				gaps[k] = to and to - corner(t, k)
			end
			if gaps[1] and gaps[2] and gaps[3] then
				t.gaps = gaps
				table.insert(paired, t)
			end
		end
		if #paired == 0 then
			fail("The cages of the WrapDeformer and WrapTarget share no UVs")
		end
		local near = host.surfaceIndex(paired)
		return function(p)
			local t, u, v, w = near(p.X, p.Y, p.Z)
			return p + t.gaps[1] * u + t.gaps[2] * v + t.gaps[3] * w
		end, part
	end

	host.ownArguments = host.ownArguments or {}
	host.ownArguments["WrapDeformer.SetCageMeshContent"] = true
	method("WrapDeformer", "SetCageMeshContent", function(d, content, origin)
		if type(content) == "number" or type(content) == "string" then
			content = env.Content.fromUri(tostring(content))
		end
		if content == nil then
			error("Argument 1 missing or nil", 2)
		elseif typeof(content) ~= "Content" then
			error(`Unable to cast {host.castName(content)} to Content`, 2)
		elseif origin ~= nil and typeof(origin) ~= "CFrame" then
			error(`Unable to cast {host.castName(origin)} to CoordinateFrame`, 2)
		end
		d.CageMeshContent = content
		if origin then
			d.CageOrigin = origin
		end
	end)
	local function failing(name)
		return function(why)
			error(`WrapDeformer:{name}(): {why}`, 0)
		end
	end
	method("WrapDeformer", "GetDeformedCFrameAsync", function(d, cf)
		if cf == nil then
			error("Argument 1 missing or nil", 2)
		elseif typeof(cf) ~= "CFrame" then
			error(`Unable to cast {typeof(cf)} to CoordinateFrame`, 2)
		end
		local move, part = field(d, failing("GetDeformedCFrameAsync"), "Failed to fetch assets")
		local scale = meshScale(part)
		local to = move(cf.Position / scale) * scale
		env.task.wait()
		return cf.Rotation + to
	end)
	method("WrapDeformer", "CreateEditableMeshAsync", function(d)
		local fail = failing("CreateEditableMeshAsync")
		local move, part = field(d, fail, "WrapDeformer must be a child of the DataModel")
		local mesh = host.deformedMesh(part.MeshContent, part.MeshId, move)
		if not mesh then
			fail("Failed to fetch assets")
		end
		env.task.wait()
		return mesh
	end)

	-- Attachments follow the deformed mesh. Hidden surface data only affects what is
	-- drawn, so none is made. A second call starts from where the attachment was
	-- before the first, unless something moved it since.
	local corrected = {}
	method("AvatarCreationService", "PrepareAvatarForPreviewAsync", function(_, model)
		if model == nil then
			error("Argument 1 missing or nil", 2)
		elseif typeof(model) ~= "Instance" then
			error(`Unable to cast {typeof(model)} to Object`, 2)
		elseif not model:IsA("Model") then
			error("Argument 1 is invalid: expected 'Model' instance type", 2)
		elseif not model:FindFirstChildOfClass("Humanoid") then
			error("AvatarCreationService:PrepareAvatarForPreviewAsync - Humanoid not found in model.", 2)
		end
		local plan = {}
		for _, d in model:GetDescendants() do
			if not d:IsA("WrapDeformer") or not hasCage(d) then
				continue
			end
			local move, part = field(d, function(why)
				error(`AvatarCreationService:PrepareAvatarForPreviewAsync - {why}`, 0)
			end, "WrapDeformer must be a child of the DataModel")
			local scale = meshScale(part)
			for _, a in part:GetChildren() do
				if a:IsA("Attachment") then
					local last = corrected[a]
					local from = if last and last.to == a.Position then last.from else a.Position
					table.insert(plan, { a = a, from = from, to = move(from / scale) * scale })
				end
			end
		end
		env.task.wait()
		for _, step in plan do
			if not host.isDestroyed(step.a) then
				step.a.Position = step.to
				corrected[step.a] = { from = step.from, to = step.a.Position }
			end
		end
	end)
end
