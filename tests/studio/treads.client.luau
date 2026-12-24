-- The client's side of treads.luau.
local RS = game:GetService("ReplicatedStorage")
local ask = RS:WaitForChild("Ask")
local T, M, V = workspace.Terrain, Enum.Material, Vector3.new
local C0 = V(32, 32, 32)
local AX = { x = V(1, 0, 0), y = V(0, 1, 0), z = V(0, 0, 1) }
local function solid(at) local _, o = T:ReadVoxels(Region3.new(at - V(4, 4, 4), at + V(4, 4, 4)):ExpandToGrid(4), 4) return o[1][1][1] > 0 end
local function row(f) local s, a, last = {}, nil, nil for k = -14, 14 do if f(k) then a = a or k last = k elseif a then table.insert(s, a .. ":" .. last) a = nil end end if a then table.insert(s, a .. ":" .. last) end return table.concat(s, " ") end
local C = {}
function C.all() local s = {} for _, n in { "x", "y", "z" } do table.insert(s, n .. " " .. row(function(k) return solid(C0 + AX[n] * 64 * k) end) .. " / " .. row(function(k) return workspace:FindFirstChild((if k == 0 then "x" else n) .. k) ~= nil end)) end return table.concat(s, ", ") end
function C.look(at) local s = {} local m, o = T:ReadVoxels(Region3.new(at - V(4, 4, 4), at + V(20, 12, 4)):ExpandToGrid(4), 4) for y = 1, 4 do for x = 1, 6 do table.insert(s, string.sub(m[x][y][1].Name, 1, 1)) end table.insert(s, " ") end return table.concat(s) end
function C.edit(at, m) T:FillBlock(CFrame.new(at), V(8, 8, 8), M[m]) return "done" end
ask.OnClientInvoke = function(cmd, ...) local r = table.pack(pcall(C[cmd], ...)) if r[1] then return table.unpack(r, 2, r.n) end return "ERR " .. tostring(r[2]) end
RS:WaitForChild("Ready"):FireServer()
