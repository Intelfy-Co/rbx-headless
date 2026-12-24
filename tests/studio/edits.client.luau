-- The client's side of edits.luau.
local RS = game:GetService("ReplicatedStorage")
local ask = RS:WaitForChild("Ask")
local T, M, V = workspace.Terrain, Enum.Material, Vector3.new
local function top(x, z, from) local r = workspace:Raycast(V(x, from or 60, z), V(0, -100, 0)) return if r then string.format("%.1f%s", r.Position.Y, string.sub(r.Material.Name, 1, 1)) else "-" end
local C = {}
function C.now(x0)
	local s = {}
	for i = 1, 6 do
		local x = x0 + i * 40
		T:FillBlock(CFrame.new(x, 4, 0), V(16, 8, 16), M.Rock)
		local a = top(x, 0) local o = #workspace:GetPartBoundsInBox(CFrame.new(x, 4, 0), V(2, 2, 2)) task.wait()
		local b = top(x, 0) T:FillBlock(CFrame.new(x, 12, 0), V(16, 8, 16), M.Sand) local c = top(x, 0) task.wait() local d = top(x, 0)
		T:FillBlock(CFrame.new(x, 12, 0), V(16, 8, 16), M.Air) local e = top(x, 0) task.wait() local f = top(x, 0)
		s[i] = `{a} {o} {b} {c} {d} {e} {f}`
	end
	return table.concat(s, ", ")
end
function C.fill(at, size, m) T:FillBlock(CFrame.new(at), size, M[m]) end
function C.cells() return T:CountCells() end
function C.grid(x, z) local m = T:ReadVoxels(Region3.new(V(x - 32, 0, z - 32), V(x + 32, 4, z + 32)), 4) local s = {} for k = 1, 16 do local r = {} for i = 1, 16 do r[i] = string.sub(m[i][1][k].Name, 1, 1) end s[k] = table.concat(r) end return table.concat(s, " ") end
function C.blast(at) local n = T:CountCells() local e = Instance.new("Explosion") e.Position = at e.BlastRadius = 10 e.Parent = workspace task.wait(0.5) return T:CountCells() - n end
ask.OnClientInvoke = function(cmd, ...) local r = table.pack(pcall(C[cmd], ...)) if r[1] then return table.unpack(r, 2, r.n) end return "ERR " .. tostring(r[2]) end
RS:WaitForChild("Ready"):FireServer()
