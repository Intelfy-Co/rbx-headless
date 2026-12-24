-- The client's side of soils.luau.
local RS = game:GetService("ReplicatedStorage")
local ask, say = RS:WaitForChild("Ask"), RS:WaitForChild("Say")
local T, M, V = workspace.Terrain, Enum.Material, Vector3.new
local log = {}
local function top(x, z) local r = workspace:Raycast(V(x, 60, z), V(0, -100, 0)) return if r then string.format("%.2f %s", r.Position.Y, r.Material.Name) else "none" end
local function line(x) local m = T:ReadVoxels(Region3.new(V(x - 16, 0, 0), V(x + 16, 4, 4)), 4) local s = {} for i = 1, 8 do s[i] = string.sub(m[i][1][1].Name, 1, 1) end return table.concat(s) end
say.OnClientEvent:Connect(function(n, x) table.insert(log, n .. " " .. line(x) .. " " .. top(x, 0)) end)
workspace.ChildAdded:Connect(function(p) if p.Name == "after" then table.insert(log, "part after " .. line(-200)) elseif p.Name == "before" then table.insert(log, "part before " .. line(-300)) end end)
local C = {}
function C.sameframe() T:FillBlock(CFrame.new(-60, 4, 0), V(8, 8, 8), M.Rock) local s = top(-60, 0) task.wait() return s, top(-60, 0) end
function C.fill(x, y, z, size, m) T:FillBlock(CFrame.new(x, y, z), size, M[m]) end
function C.line(x) return line(x) end
function C.log() local s = table.concat(log, "; ") log = {} return s end
function C.clear() T:Clear() end
function C.cells() return T:CountCells() end
local AX = { x = V(1, 0, 0), y = V(0, 1, 0), z = V(0, 0, 1) }
function C.singles(at) for _, a in AX do for k = -12, 12 do if k ~= 0 then T:FillBlock(CFrame.new(at + a * 16 * k), V(4, 4, 4), M.Mud) end end end end
function C.left(at) local s = {} for _, n in { "x", "y", "z" } do local r, a, last = {}, nil, nil for k = -12, 12 do local p = at + AX[n] * 16 * k local _, o = T:ReadVoxels(Region3.new(p - V(2, 2, 2), p + V(2, 2, 2)), 4) if o[1][1][1] > 0 then a = a or k last = k elseif a then table.insert(r, a .. ":" .. last) a = nil end end if a then table.insert(r, a .. ":" .. last) end table.insert(s, n .. " " .. table.concat(r, " ")) end return table.concat(s, ", ") end
ask.OnClientInvoke = function(cmd, ...) local r = table.pack(pcall(C[cmd], ...)) if r[1] then return table.unpack(r, 2, r.n) end return "ERR " .. tostring(r[2]) end
RS:WaitForChild("Ready"):FireServer()
