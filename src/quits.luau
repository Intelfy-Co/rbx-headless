-- Players that leave the game, by headless.leave, a kick, a ban, a teleport or a script that
-- takes them out of Players, in the order that Studio showed on 2026-12-23: the character
-- and the PlayerGui go first, then the team and Players tell, and then the player itself
-- goes, for good. The character is destroyed a second later.
return function(host, env, players)
	local headless = env.headless
	-- Those that left, and what became of them.
	local left, reasons = host.byObject(), host.byObject()
	function host.hasLeft(player)
		return left[player] ~= nil
	end
	-- What a player that leaves `from` for `to` does as its ancestors hear that it goes: right
	-- after they heard of itself, and after they heard of all it holds.
	function host.quits(player, from, to)
		if from ~= players or to == players or left[player] then
			return nil
		end
		return function()
			player.Character = nil
			local gui = player:FindFirstChildOfClass("PlayerGui")
			if gui then
				gui.Parent = nil
			end
		end, function()
			host.keep(left, player, true)
			host.leaveTeam(player)
			players.PlayerRemoving:fire(player, reasons[player] or Enum.PlayerExitReason.Unknown)
			headless.playerEvent("PlayerRemoving", player)
			headless.disconnect(player)
			host.disconnected(player)
		end
	end
	-- Right after it left.
	function host.quit(player)
		if left[player] then
			host.rawSet(player, "Team", nil)
			host.syncClients()
		end
	end
	function headless.leave(player, reason)
		assert(player.Parent == players, "Player already left")
		host.keep(reasons, player, reason)
		player.Parent = nil
	end
end
