-- Text under a server's PlayerGui and from its TextService.
local pl = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait()
local g = Instance.new("ScreenGui") g.Parent = pl:WaitForChild("PlayerGui")
local function lab(name, text, fn) local l = Instance.new("TextLabel") l.Size = UDim2.fromOffset(200, 50) l.TextSize = 20 l.Text = text fn(l) l.Parent = g task.wait(.3) P("label " .. name, l.TextBounds, l.TextFits, l.AbsoluteSize) end
lab("hello", "Hello", function() end)
lab("long", ("x"):rep(40), function() end)
lab("wrapped", ("x"):rep(40), function(l) l.TextWrapped = true end)
lab("scaled", ("x"):rep(40), function(l) l.TextWrapped = true l.TextScaled = true end)
lab("lines", "a\nbb", function() end)
local TS = game:GetService("TextService")
local p = Instance.new("GetTextBoundsParams") p.Size = 20
local function tb(name, text, w, rich) p.Text = text p.Width = w p.RichText = rich P("bounds " .. name, TS:GetTextBoundsAsync(p)) end
tb("plain", "Hello world!", 0, false) tb("wrapped", "Hello world!", 50, false) tb("bold", "<b>Hi</b> &amp;", 0, true) tb("hi", "Hi &amp;", 0, true)
tb("sizes", 'Hello <i>wide</i> <font size="30">world</font>', 0, true)
