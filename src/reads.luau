-- How the simulator reads what an instance itself holds. src/reads.rs answers most reads,
-- the instance library the rest.
return function(host, library)
	-- The library's own methods, which it finds before anything else.
	local methods = {}
	for _, name in
		{
			"AddTag",
			"ClearAllChildren",
			"Clone",
			"Destroy",
			"FindFirstAncestor",
			"FindFirstAncestorOfClass",
			"FindFirstAncestorWhichIsA",
			"FindFirstChild",
			"FindFirstChildOfClass",
			"FindFirstChildWhichIsA",
			"FindService",
			"GetAttribute",
			"GetAttributes",
			"GetChildren",
			"GetDebugId",
			"GetDescendants",
			"GetFullName",
			"GetMaterialColor",
			"GetService",
			"GetTags",
			"HasTag",
			"IsA",
			"IsAncestorOf",
			"IsDescendantOf",
			"QueryDescendants",
			"RemoveTag",
			"SetAttribute",
			"SetMaterialColor",
		}
	do
		methods[name] = host.finds[name] or library(game, name)
	end
	local quick, slow = host.quickRead(library), host.slowRead
	return function(o, k)
		local method = methods[k]
		if method then
			return method
		end
		local v = quick(o, k)
		if v == slow then
			return library(o, k)
		end
		return v
	end
end
