-- Routes over 320 random maps, 4 on each, that were kept out of the work on paths: blocks on
-- whole studs (k0, k1), anywhere (k2) and turned (k3), on floors 80 by 80 at height 900.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local PS = game:GetService("PathfindingService")
for _, seed in { 91, 92, 93, 94, 95, 96, 97, 98 } do
	local R, parts, routes = Random.new(seed), {}, {}
	local function block(size, frame) table.insert(parts, part({ Anchored = true, Size = size, CFrame = frame })) end
	for i = 1, 40 do
		local o = V((i - 1) % 8 * 128 + 32, 900, -8960 + math.floor((i - 1) / 8) * 128 + 32)
		block(V(80, 1, 80), CFrame.new(o + V(0, -0.5, 0)))
		local kind = (i - 1) % 4
		for _ = 1, R:NextInteger(3, 8) do
			local w, d, h = R:NextInteger(2, 20), R:NextInteger(2, 20), R:NextInteger(1, 9)
			local x, z, a = R:NextInteger(-28, 28), R:NextInteger(-28, 28), 0
			if kind >= 2 then w += R:NextNumber() d += R:NextNumber() h += R:NextNumber() x += R:NextNumber() z += R:NextNumber() end
			if kind == 3 then a = R:NextNumber(0, 3) end
			block(V(w, h, d), CFrame.new(o + V(x, h / 2, z)) * CFrame.Angles(0, a, 0))
		end
		for q = 1, 4 do
			local from = V(R:NextNumber(-38, 38), R:NextInteger(1, 9), R:NextNumber(-38, 38))
			local to = V(R:NextNumber(-38, 38), R:NextInteger(1, 9), R:NextNumber(-38, 38))
			local radius, jump = ({ 1, 0.5, 1.5, 2.5 })[R:NextInteger(1, 4)], R:NextInteger(1, 2) == 1
			table.insert(routes, { `k{kind} {seed}.{i}.{q} r{radius}{if jump then " j" else ""}`, o, from, to, radius, jump })
		end
	end
	task.wait(6)
	for _, r in routes do
		T(r[1], function()
			local o = r[2]
			local p = PS:CreatePath({ AgentCanJump = r[6], AgentRadius = r[5], WaypointSpacing = 1000 })
			p:ComputeAsync(o + r[3], o + r[4])
			local s = {}
			for _, w in p:GetWaypoints() do
				local at = w.Position - o
				table.insert(s, string.format("%.2f,%.2f,%.2f", at.X, at.Y, at.Z) .. (if w.Action == Enum.PathWaypointAction.Jump then "J" else ""))
			end
			return `{if #s > 0 then "Success" else "NoPath"} {#s} {table.concat(s, " ")}`
		end)
	end
	for _, p in parts do p:Destroy() end
	task.wait(1)
end
