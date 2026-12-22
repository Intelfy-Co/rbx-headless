-- Densities the library rounds to two decimals, and Water's friction, as Studio
-- returned them on 2026-12-22.
local DENSITY = {
	Marble = 2.563,
	Basalt = 2.691,
	Slate = 2.691,
	CrackedLava = 2.691,
	Concrete = 2.403,
	Limestone = 2.691,
	Granite = 2.691,
	Pavement = 2.691,
	Brick = 1.922,
	Pebble = 2.403,
	Cobblestone = 2.691,
	Rock = 2.691,
	Sandstone = 2.691,
	Sand = 1.602,
	Salt = 2.165,
	Ice = 0.919,
	Glacier = 0.919,
	Glass = 2.403,
	ForceField = 2.403,
}
return function(library)
	local new = library.new
	local exact = table.clone(library)
	function exact.new(first, ...)
		if select("#", ...) > 0 or type(first) ~= "userdata" then
			return new(first, ...)
		end
		local p = new(first)
		local density = DENSITY[first.Name]
		local friction = if first.Name == "Water" then 0.005 else p.Friction
		if density or friction ~= p.Friction then
			return new(density or p.Density, friction, p.Elasticity, p.FrictionWeight, p.ElasticityWeight, p.AcousticAbsorption)
		end
		return p
	end
	return table.freeze(exact)
end
