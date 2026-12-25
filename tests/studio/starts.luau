-- What a client sees before its first frame is drawn, and how it hears of its screen. The
-- client part ran in ReplicatedFirst and again in StarterGui, which starts about the time
-- of the second frame.
_G.say("PlayerScripts")
while not _G.done do task.wait() end
_G.say("PlayerScripts later")
local all = _G.full
table.insert(_G.log, _G.again)
for _, line in _G.log do
	-- The window's own size is told as W and H.
	line = line:gsub("(%-?[%d%.]+),(%-?[%d%.]+)", function(x, y)
		local a, b = tonumber(x), tonumber(y)
		for _, by in { 1, 2 } do
			for _, less in { 0, 58, 116 } do
				if a == all.X / by and b == (all.Y - less) / by then
					return `{if by == 1 then "W" else "W/2"},{if by == 1 then "H" else "H/2"}{if less > 0 then " less " .. less else ""}`
				end
			end
		end
		return nil
	end)
	local name, rest = line:match("^(.-): (.*)$")
	P(name, rest)
end
