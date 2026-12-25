-- Tools: equipping, putting away, activating, and the weld that holds a handle to the
-- hand, in the order Studio playtests on 2026-12-22 showed.
return function(host, env)
	local method = host.method
	local headless = env.headless
	-- A tool is equipped while its parent is a character in the Workspace: a model with
	-- a Humanoid. One that requires a handle also needs a part named Handle, and a
	-- character whole enough to hold it: an R15 rig's RightHand, or an R6 rig's Torso,
	-- Right Arm and Right Shoulder. Leaving, losing the handle and getting one count
	-- too.
	local function holder(tool)
		local m = tool.Parent
		return if m and m:IsA("Model") then m:FindFirstChildOfClass("Humanoid") else nil
	end
	local function playerOf(character)
		local root = character:FindFirstAncestorOfClass("DataModel")
		return if root then root:GetService("Players"):GetPlayerFromCharacter(character) else nil
	end
	local function handleOf(tool)
		local handle = tool:FindFirstChild("Handle")
		return if handle and handle:IsA("BasePart") then handle else nil
	end
	-- The hand that holds tools, and whether the rig can hold one that needs a handle.
	local function handOf(character)
		local hand = character:FindFirstChild("RightHand")
		if hand and hand:IsA("BasePart") then
			return hand, true
		end
		hand = character:FindFirstChild("Right Arm")
		if not hand or not hand:IsA("BasePart") then
			return nil, false
		end
		local torso = character:FindFirstChild("Torso")
		return hand, torso ~= nil and torso:FindFirstChild("Right Shoulder") ~= nil
	end
	-- Equipped fires first, with a mouse that is active on the client of the tool's
	-- player alone. Then a Weld named RightGrip holds the Handle to the hand: Part0 is
	-- the hand, C0 its RightGripAttachment and C1 the tool's Grip, which it follows.
	-- The player's client makes the weld for a tool out of the Backpack, so on the
	-- server it comes about three frames later. The side that owns the tool makes it
	-- here, and a client's copy of a server tool gets it by replication. A held handle
	-- does not collide, and always collides once the tool is put away.
	local held, dropped, count = {}, {}, 0
	local function release(tool)
		local state = held[tool]
		if not state then
			return
		end
		held[tool] = nil
		rawset(tool.Equipped, "already", nil)
		if state.weld then
			if state.client then
				dropped[tool] = state.weld
			else
				state.weld:Destroy()
			end
		end
		if state.handle then
			state.handle.CanCollide = true
		end
		tool.Unequipped:fire()
		host.dropToolMouse(state.mouse)
	end
	local function weld(tool, state)
		if held[tool] ~= state or state.weld or not state.handle or state.handle.Parent ~= tool then
			return
		end
		local hand = state.hand
		local attachment = hand:FindFirstChild("RightGripAttachment")
		local grip = Instance.new("Weld")
		grip.Name = "RightGrip"
		grip.C0 = if attachment and attachment:IsA("Attachment")
			then attachment.CFrame
			else CFrame.new(0, if hand.Name == "RightHand" then -0.2 else -1, 0, 1, 0, 0, 0, 0, 1, 0, -1, 0)
		grip.C1 = tool.Grip
		grip.Part0, grip.Part1 = hand, state.handle
		state.weld = grip
		grip.Parent = hand
		host.placeJoints(state.character)
	end
	local function equip(tool, from, moved)
		local character = tool.Parent
		if
			held[tool]
			or not character
			or not holder(tool)
			or not character:FindFirstAncestorOfClass("Workspace")
		then
			return
		end
		local handle, hand, whole = handleOf(tool), handOf(character)
		if tool.RequiresHandle and not (handle and whole) then
			return
		end
		local player = playerOf(character)
		local copy = host.original(tool)
		local me = player and player.Parent.LocalPlayer
		count += 1
		local state = { character = character, client = me ~= nil, hand = hand, order = count }
		held[tool] = state
		if handle and hand and not copy then
			state.handle = handle
			handle.CanCollide = false
		end
		state.mouse = host.toolMouse(if me and me == player then player else nil)
		-- Its parent is still being set while an Equipped handler runs, so no handler can
		-- set it again.
		host.moving[tool] = moved or host.moving[tool]
		-- A listener that comes while the tool is held hears of it at once.
		rawset(tool.Equipped, "already", function()
			return state.mouse
		end)
		tool.Equipped:fire(state.mouse)
		if moved then
			host.moving[tool] = nil
		end
		if from and from:IsA("Backpack") and not me and player and headless.clientGame(player) then
			env.task.delay(0.045, weld, tool, state)
		else
			weld(tool, state)
		end
	end
	host.afterWrite.Grip = function(tool)
		local state = held[tool]
		local grip = state and state.weld
		if grip and grip.Parent and grip.C1 ~= tool.Grip then
			grip.C1 = tool.Grip
			host.placeJoints(state.character)
		end
	end
	-- A tool leaves its character before its AncestryChanged fires, and a handle comes
	-- and goes with the parent's ChildAdded and ChildRemoved.
	function host.toolMoved(o, class, from, to)
		if class == "Tool" then
			release(o)
		elseif o.Name == "Handle" then
			local state = from and held[from]
			if state and state.handle == o then
				if from.RequiresHandle then
					release(from)
				elseif state.weld then
					state.weld:Destroy()
					state.weld, state.handle = nil, nil
				end
			end
			if to and to.ClassName == "Tool" then
				state = held[to]
				if not state then
					equip(to)
				elseif not state.handle and state.hand and o:IsA("BasePart") and not host.original(to) then
					state.handle = o
					o.CanCollide = false
					weld(to, state)
				end
			end
		end
	end
	local afterParent = host.afterWrite.Parent
	host.afterWrite.Parent = function(tool, parent, old, ...)
		if afterParent then
			afterParent(tool, parent, old, ...)
		end
		if not tool:IsA("Tool") then
			local class = tool.ClassName
			if class == "Path" or class == "Tween" then
				host.pinned[tool] = parent and true or nil
			end
			return
		end
		-- ContextActionService reports Tool children added to or removed from the
		-- local player's character.
		local world = tool:FindFirstAncestorOfClass("DataModel") or (old and old:FindFirstAncestorOfClass("DataModel"))
		local me = world and world:GetService("Players").LocalPlayer
		local character = me and me.Character
		if character and parent ~= old and (parent == character or old == character) then
			local cas = world:GetService("ContextActionService")
			if old == character then
				cas.LocalToolUnequipped:fire(tool)
			end
			if parent == character then
				cas.LocalToolEquipped:fire(tool)
			end
		end
		-- A client moves its own tools between its Backpack and character, and drops
		-- an equipped tool whose CanBeDropped is true into the Workspace, and the
		-- server takes each move, as Roblox's default backpack relies on. Other
		-- client writes to a tool's Parent stay on that client.
		local original = me and parent ~= old and host.placed ~= tool and host.original(tool)
		if original then
			local function own(o)
				return o ~= nil and (o == character or (o:IsA("Backpack") and o.Parent == me))
			end
			local drop = old == character and parent == world:GetService("Workspace") and tool.CanBeDropped
			local target = (own(old) and (own(parent) or drop)) and host.original(parent)
			if target and original.Parent ~= target then
				local before = host.movedBy
				host.movedBy = { tool = original, player = host.original(me) or me }
				original.Parent = target
				host.movedBy = before
			end
		end
		if dropped[tool] then
			dropped[tool]:Destroy()
			dropped[tool] = nil
		end
		if parent ~= old then
			equip(tool, old, true)
		end
	end
	-- A character that leaves its Workspace lets go of its tools before AncestryChanged.
	function host.letGo(o, to)
		if not next(held) then
			return
		end
		for tool, state in table.clone(held) do
			local character = state.character
			if (character == o or character:IsDescendantOf(o)) and not (to and (to.ClassName == "Workspace" or to:FindFirstAncestorOfClass("Workspace"))) then
				release(tool)
			end
		end
	end
	-- The tool a click uses: the one taken in the hand last.
	function host.toolInHand(character)
		local last, order = nil, 0
		for tool, state in held do
			if state.character == character and state.order > order then
				last, order = tool, state.order
			end
		end
		return last
	end
	method("ContextActionService", "GetCurrentLocalToolIcon", function(cas)
		local me = cas.Parent and cas.Parent:GetService("Players").LocalPlayer
		local character = me and me.Character
		local tool = character and character:FindFirstChildOfClass("Tool")
		return if tool then tool.TextureId else ""
	end)
	-- A character with no player has no backpack, so its tools leave the game. A player
	-- outside Play may have none yet and gets one; in Play one without it keeps them.
	local function putAway(character)
		local player = playerOf(character)
		for _, tool in character:GetChildren() do
			if tool:IsA("Tool") then
				local backpack = player and player:FindFirstChildOfClass("Backpack")
				if player and not backpack then
					if host.playing then
						continue
					end
					backpack = Instance.new("Backpack")
					backpack.Parent = player
				end
				tool.Parent = backpack
			end
		end
	end
	local function characterOf(h)
		local character = h.Parent
		return if character and character:FindFirstAncestorOfClass("Workspace") then character else nil
	end
	method("Humanoid", "UnequipTools", function(h)
		local character = characterOf(h)
		if character then
			putAway(character)
		end
	end)
	-- A tool that is already in the hand is put away and taken out again.
	method("Humanoid", "EquipTool", function(h, tool)
		local character = characterOf(h)
		if character and typeof(tool) == "Instance" and tool:IsA("Tool") then
			putAway(character)
			tool.Parent = character
		end
	end)
	-- Activation fires on the side that calls it. A client's activation also reaches the server.
	for name, key in { Activate = "Activated", Deactivate = "Deactivated" } do
		method("Tool", name, function(tool)
			if not tool.Enabled or not held[tool] then
				return
			end
			tool[key]:fire()
			local original = host.original(tool)
			if original and original.Enabled and held[original] then
				original[key]:fire()
			end
		end)
	end
end
