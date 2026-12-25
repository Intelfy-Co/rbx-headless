local me = game:GetService("Players").LocalPlayer
local RS = game:GetService("RunService")
local function pair(v) return string.format("%g,%g", v.X, v.Y) end
if not _G.log then
	_G.log = {}
	local function screen(name, ignore)
		local g = Instance.new("ScreenGui") g.Name = name g.IgnoreGuiInset = ignore
		local f = Instance.new("Frame") f.Name = "F" f.Size = UDim2.fromScale(.5, .5) f.Position = UDim2.fromScale(.5, .5) f.Parent = g
		g.Parent = me:WaitForChild("PlayerGui")
		return g
	end
	local whole, below = screen("Whole", true), screen("Below", false)
	function _G.say(what)
		local cam, mouse = workspace.CurrentCamera, me:GetMouse()
		local s = {}
		for _, g in { whole, below } do table.insert(s, `{g.Name} {pair(g.AbsoluteSize)} at {pair(g.AbsolutePosition)} half {pair(g.F.AbsoluteSize)} at {pair(g.F.AbsolutePosition)}`) end
		table.insert(_G.log, `{what}: camera {pair(cam.ViewportSize)} mouse {pair(Vector2.new(mouse.ViewSizeX, mouse.ViewSizeY))} inset {pair((game:GetService("GuiService"):GetGuiInset()))} loaded {game:IsLoaded()} {table.concat(s, " ")}`)
	end
	_G.say("ReplicatedFirst")
	local cam, over = workspace.CurrentCamera, false
	local function hear(name, o, key) o:GetPropertyChangedSignal(key):Connect(function() if not over then _G.say(`{name} {key}`) end end) end
	hear("camera", cam, "ViewportSize")
	for _, g in { whole, below } do hear(g.Name, g, "AbsoluteSize") hear(g.Name, g, "AbsolutePosition") hear(g.Name .. " half", g.F, "AbsoluteSize") hear(g.Name .. " half", g.F, "AbsolutePosition") end
	local n = 0
	local conn
	conn = RS.PreRender:Connect(function()
		n += 1
		_G.say("PreRender " .. n)
		if n == 2 then _G.full, over = cam.ViewportSize, true conn:Disconnect() task.wait(.5) _G.done = true end
	end)
else
	_G.again = `StarterGui: camera {pair(workspace.CurrentCamera.ViewportSize)} screen {pair(me.PlayerGui.Whole.AbsoluteSize)}`
end
