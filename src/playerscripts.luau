-- The scripts Roblox gives every place in Play, in StarterPlayerScripts, unless it holds
-- an instance of that name: PlayerModule with the default controls and camera,
-- PlayerScriptsLoader, which requires it, and RbxCharacterSounds. The tree, the methods
-- and fields of the controls, the actions they bind and when the sounds play are
-- Studio's, measured on 2026-12-25. The sources are the simulator's own.
return function(host)
	local starter = game:GetService("StarterPlayer")
	-- The ModuleScripts of Roblox's that the simulator's own controls and camera do
	-- without. Requiring one says so.
	local ABSENT = [[error(script:GetFullName() .. " is one of Roblox's own modules, which rbx-headless does not have: its default controls and camera are its own", 0)]]
	local MODULES = {
		CameraModule = {
			"BaseCamera",
			"BaseOcclusion",
			"CameraInput",
			"CameraToggleStateController",
			"CameraUI",
			"CameraUtils",
			"ClassicCamera",
			"Invisicam",
			"LegacyCamera",
			"MouseLockController",
			"OrbitalCamera",
			"Poppercam",
			"TransparencyController",
			"VRBaseCamera",
			"VRCamera",
			"VRCameraTeleportDetector",
			"VRVehicleCamera",
			"VehicleCamera",
			"ZoomController",
		},
		CommonUtils = { "CameraWrapper", "CharacterUtil", "ConnectionUtil", "FlagUtil" },
		ControlModule = {
			"AvatarAbilitiesInterface",
			"BaseCharacterController",
			"ClickToMoveController",
			"ClickToMoveDisplay",
			"DynamicThumbstick",
			"Gamepad",
			"Keyboard",
			"PathDisplay",
			"TouchJump",
			"TouchThumbstick",
			"VRNavigation",
			"VehicleController",
		},
		VehicleCamera = { "VehicleCameraConfig", "VehicleCameraCore" },
		ZoomController = { "Popper" },
	}
	local SOURCES = {
		CameraModule = "return {}",
		ControlModule = "return __controls",
		PlayerModule = [[
local PlayerModule = {}
PlayerModule.__index = PlayerModule
function PlayerModule.new()
	return setmetatable({
		cameras = require(script:WaitForChild("CameraModule")),
		controls = require(script:WaitForChild("ControlModule")),
	}, PlayerModule)
end
function PlayerModule:GetCameras()
	return self.cameras
end
function PlayerModule:GetControls()
	return self.controls
end
function PlayerModule:GetClickToMoveController()
	return self.controls:GetClickToMoveController()
end
return PlayerModule.new()
]],
		PlayerScriptsLoader = [[require(script.Parent:WaitForChild("PlayerModule"))]],
		-- Each client gives every character it sees nine sounds, and plays them by the
		-- Humanoid's state.
		RbxCharacterSounds = [==[
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local S = Enum.HumanoidStateType
local PLASTIC = "action_footsteps_plastic.mp3"
local LIST = {
	{ "Climbing", PLASTIC, true, 1 },
	{ "Died", "uuhhh.mp3", false, 1 },
	{ "GettingUp", "action_get_up.mp3", false, 1 },
	{ "Swimming", "action_swim.mp3", true, 1.6 },
	{ "Jumping", "action_jump.mp3", false, 1 },
	{ "Landing", "action_jump_land.mp3", false, 1 },
	{ "Splash", "impact_water.mp3", false, 1 },
	{ "FreeFalling", "action_falling.ogg", true, 1 },
	{ "Running", PLASTIC, true, 1.85 },
}
-- From this downward speed on a fall is heard, and its landing.
local FAST = 75

local function voice(character)
	local humanoid = character:WaitForChild("Humanoid", 60)
	local root = character:WaitForChild("HumanoidRootPart", 60)
	if not (humanoid and root and root:IsDescendantOf(game)) then
		return
	end
	local sounds = {}
	for _, item in LIST do
		local sound = Instance.new("Sound")
		sound.Name = item[1]
		sound.Archivable = false
		sound.EmitterSize = 5
		sound.RollOffMinDistance, sound.RollOffMaxDistance = 5, 150
		sound.Volume = 0.65
		sound.SoundId = "rbxasset://sounds/" .. item[2]
		sound.Looped, sound.PlaybackSpeed = item[3], item[4]
		sound.Parent = root
		sounds[item[1]] = sound
	end
	local function once(name)
		sounds[name].TimePosition = 0
		sounds[name].Playing = true
	end
	local function set(name, on)
		if sounds[name].Playing ~= on then
			sounds[name].Playing = on
		end
	end
	local function sinking()
		return -root.AssemblyLinearVelocity.Y
	end
	-- What a state keeps up from frame to frame, and which sound goes on in it.
	local each = {
		[S.Running] = function()
			local v = root.AssemblyLinearVelocity
			set("Running", Vector3.new(v.X, 0, v.Z).Magnitude > 0.5)
		end,
		[S.Climbing] = function()
			set("Climbing", math.abs(root.AssemblyLinearVelocity.Y) > 0.1)
		end,
		[S.Freefall] = function(dt)
			if sinking() > FAST then
				sounds.FreeFalling.Volume = math.clamp(sounds.FreeFalling.Volume + 0.9 * dt, 0, 1)
			end
		end,
	}
	local GOES_ON = { [S.Running] = "Running", [S.Climbing] = "Climbing", [S.Freefall] = "FreeFalling", [S.Swimming] = "Swimming" }
	local enter = {
		[S.Freefall] = function()
			sounds.FreeFalling.Volume = 0
		end,
		[S.Landed] = function()
			if sinking() > FAST then
				sounds.Landing.Volume = math.clamp((sinking() - 50) / 50, 0, 1)
				once("Landing")
			end
		end,
		[S.Swimming] = function()
			local speed = math.abs(sinking())
			if speed > 0.1 then
				sounds.Splash.Volume = math.clamp(0.28 + (speed - 100) * 0.72 / 250, 0, 1)
				once("Splash")
			end
		end,
	}
	for state, name in { [S.Jumping] = "Jumping", [S.GettingUp] = "GettingUp", [S.Dead] = "Died" } do
		enter[state] = function()
			once(name)
		end
	end
	local state = humanoid:GetState()
	if state == S.RunningNoPhysics then
		state = S.Running
	end
	local connections = {}
	table.insert(connections, humanoid.StateChanged:Connect(function(_, now)
		if now == S.RunningNoPhysics then
			now = S.Running
		end
		if now == state then
			return
		end
		local kept = GOES_ON[now]
		for _, name in GOES_ON do
			if name ~= kept then
				set(name, false)
			end
		end
		state = now
		if enter[now] then
			enter[now]()
		end
		if kept then
			set(kept, true)
		end
	end))
	table.insert(connections, RunService.Stepped:Connect(function(_, dt)
		local step = each[state]
		if step then
			step(dt)
		end
	end))
	local function stop()
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
	end
	for _, o in { character, humanoid, root } do
		table.insert(connections, o.AncestryChanged:Connect(function()
			if not o:IsDescendantOf(game) or o ~= character and not o:IsDescendantOf(character) then
				stop()
			end
		end))
	end
end
local function greet(player)
	if player.Character then
		task.spawn(voice, player.Character)
	end
	player.CharacterAdded:Connect(voice)
end
for _, player in Players:GetPlayers() do
	task.spawn(greet, player)
end
Players.PlayerAdded:Connect(greet)
]==],
	}
	local function make(class, name, parent)
		local o = Instance.new(class)
		o.Name = name
		if class ~= "Folder" then
			o.Source = SOURCES[name] or ABSENT
		end
		for _, child in MODULES[name] or {} do
			make("ModuleScript", child, o)
		end
		o.Parent = parent
		return o
	end
	local BUILD = {
		PlayerScriptsLoader = function()
			return make("LocalScript", "PlayerScriptsLoader")
		end,
		RbxCharacterSounds = function()
			local sounds = make("LocalScript", "RbxCharacterSounds")
			make("ModuleScript", "AtomicBinding", sounds)
			return sounds
		end,
		PlayerModule = function()
			local module = make("ModuleScript", "PlayerModule")
			make("ModuleScript", "CameraModule", module)
			make("Folder", "CommonUtils", module)
			make("ModuleScript", "ControlModule", module)
			return module
		end,
	}
	local ORDER = { "PlayerScriptsLoader", "RbxCharacterSounds", "PlayerModule" }
	-- [instance] = true for those made here, on either side.
	local made = host.byObject()
	host.defaultScript = function(o)
		return o ~= nil and (made[o] == true or host.original(o) ~= nil and made[host.original(o)] == true)
	end
	function host.markDefault(o)
		made[o] = true
	end
	-- Gives a container the ones it lacks.
	function host.givePlayerScripts(container)
		for _, name in ORDER do
			if not container:FindFirstChild(name) then
				local o = BUILD[name]()
				made[o] = true
				if container:IsA("StarterPlayerScripts") then
					-- As in Studio, none of it is archivable there, though it is copied.
					for _, d in o:GetDescendants() do
						host.rawSet(d, "Archivable", false)
					end
					o.Archivable = false
				end
				o.Parent = container
			end
		end
	end
	local given = false
	function host.defaultPlayerScripts()
		local container = starter:FindFirstChildOfClass("StarterPlayerScripts")
		if container and not given then
			given = true
			host.givePlayerScripts(container)
		end
	end
	-- What a client puts into its PlayerScripts: copies of what StarterPlayerScripts holds.
	function host.copyPlayerScripts(from, to)
		for _, o in if from then from:GetChildren() else {} do
			local copy = host.cloneAnyway(o)
			if copy then
				if host.defaultScript(o) then
					made[copy] = true
				end
				copy.Parent = to
			end
		end
		host.givePlayerScripts(to)
	end

	-- The controllers behind the default controls. Each has the fields and methods that a
	-- script finds on ControlModule's activeController.
	local Pass, Begin, Cancel = Enum.ContextActionResult.Pass, Enum.UserInputState.Begin, Enum.UserInputState.Cancel
	local MEDIUM = Enum.ContextActionPriority.Medium.Value
	local MOVES = {
		{ "moveForwardAction", "forwardValue", -1, Enum.PlayerActions.CharacterForward },
		{ "moveBackwardAction", "backwardValue", 1, Enum.PlayerActions.CharacterBackward },
		{ "moveLeftAction", "leftValue", -1, Enum.PlayerActions.CharacterLeft },
		{ "moveRightAction", "rightValue", 1, Enum.PlayerActions.CharacterRight },
	}
	local function class()
		local Class = {}
		Class.__index = Class
		function Class:GetMoveVector()
			return self.moveVector
		end
		function Class:GetIsJumping()
			return self.isJumping
		end
		function Class:IsMoveVectorCameraRelative()
			return self.moveVectorIsCameraRelative
		end
		return Class
	end
	local function methodsOf(Class, methods)
		for name, fn in methods do
			Class[name] = fn
		end
		return Class
	end
	-- Actions hear a key go down or up; one that is held when they are bound, or after
	-- focus leaves a TextBox, counts only once it is pressed again.
	local function keyboard(world)
		local actions, input = world:GetService("ContextActionService"), world:GetService("UserInputService")
		local Class = methodsOf(class(), {
			UpdateMovement = function(self, state)
				self.moveVector = if state == Cancel
					then Vector3.zero
					else Vector3.new(self.leftValue + self.rightValue, 0, self.forwardValue + self.backwardValue)
			end,
			UpdateJump = function(self)
				self.isJumping = self.jumpRequested
			end,
			BindContextActions = function(self)
				for _, move in MOVES do
					actions:BindActionAtPriority(move[1], function(_, state)
						self[move[2]] = if state == Begin then move[3] else 0
						self:UpdateMovement(state)
						return Pass
					end, false, self.CONTROL_ACTION_PRIORITY, move[4])
				end
				actions:BindActionAtPriority("jumpAction", function(_, state)
					self.jumpRequested = self.jumpEnabled and state == Begin
					self:UpdateJump()
					return Pass
				end, false, self.CONTROL_ACTION_PRIORITY, Enum.PlayerActions.CharacterJump)
			end,
			ConnectFocusEventListeners = function(self)
				self.heard = {}
				for _, name in { "TextBoxFocusReleased", "WindowFocused", "WindowFocusReleased" } do
					table.insert(self.heard, input[name]:Connect(function()
						self:rest()
					end))
				end
			end,
			rest = function(self)
				self.forwardValue, self.backwardValue, self.leftValue, self.rightValue = 0, 0, 0, 0
				self.moveVector, self.jumpRequested = Vector3.zero, false
				self:UpdateJump()
			end,
			Enable = function(self, on)
				on = on == true
				if on == self.enabled then
					return true
				end
				self:rest()
				self.enabled = on
				if on then
					self:BindContextActions()
					self:ConnectFocusEventListeners()
				else
					for _, move in MOVES do
						actions:UnbindAction(move[1])
					end
					actions:UnbindAction("jumpAction")
					for _, connection in self.heard or {} do
						connection:Disconnect()
					end
					self.heard = nil
				end
				return true
			end,
		})
		function Class.new()
			return setmetatable({
				CONTROL_ACTION_PRIORITY = MEDIUM,
				enabled = false,
				moveVector = Vector3.zero,
				moveVectorIsCameraRelative = true,
				isJumping = false,
				jumpEnabled = true,
				jumpRequested = false,
				forwardValue = 0,
				backwardValue = 0,
				leftValue = 0,
				rightValue = 0,
			}, Class)
		end
		return Class
	end
	-- The click-to-move controller: the keyboard's, with what sets how it walks.
	local function clicker(world, click)
		local Class = keyboard(world)
		local set = click.set
		for name in set do
			Class["Get" .. name] = function()
				return set[name]
			end
			Class["Set" .. name] = function(_, value)
				set[name] = value
			end
		end
		function Class:GetAgentSizeIncreaseFactor()
			return (set.AgentSizeIncreaseFactor - 1) * 100
		end
		function Class:SetAgentSizeIncreaseFactor(percent)
			set.AgentSizeIncreaseFactor = 1 + percent / 100
		end
		function Class:GetIgnoredPartsTag()
			return set.IgnoredPartsTag
		end
		function Class:SetIgnoredPartsTag(tag)
			world:GetService("CollectionService"):GetInstanceAddedSignal(tag)
			set.IgnoredPartsTag = tag
		end
		function Class:GetUserJumpEnabled()
			return self.jumpEnabled
		end
		function Class:SetUserJumpEnabled(on)
			self.jumpEnabled = on
		end
		function Class:MoveTo(position, show, direct)
			return click.moveTo(position, show, direct)
		end
		function Class:CleanupPath()
			click.cancel()
		end
		function Class:Stop()
			click.cancel()
		end
		local make = Class.new
		function Class.new()
			local self = make()
			self.fingerTouches, self.numUnsunkTouches = {}, 0
			self.keyboardMoveVector, self.mouse2DownPos = Vector3.zero, Vector2.zero
			self.mouse2DownTime, self.mouse2UpTime = host.clock(), host.clock()
			self.running, self.wasdEnabled = false, false
			self.jumpRequested = nil
			return self
		end
		return Class
	end
	-- Roblox's gamepad controls: moveThumbstick and jumpAction, at Medium priority, walk
	-- the character from the lowest-numbered connected gamepad's left thumbstick past a
	-- 0.2 dead zone, at its tilt, and jump it while ButtonA is held, sinking both.
	local function gamepad(world)
		local actions, input = world:GetService("ContextActionService"), world:GetService("UserInputService")
		local Sink = Enum.ContextActionResult.Sink
		local Class = methodsOf(class(), {
			GetHighestPriorityGamepad = function()
				local best
				for _, kind in input:GetConnectedGamepads() do
					if not best or kind.Value < best.Value then
						best = kind
					end
				end
				return best or Enum.UserInputType.None
			end,
			BindContextActions = function(self)
				actions:BindActionAtPriority("jumpAction", function(_, state)
					self.isJumping = state == Begin
					return Sink
				end, false, self.CONTROL_ACTION_PRIORITY, Enum.KeyCode.ButtonA)
				actions:BindActionAtPriority("moveThumbstick", function(_, state, io)
					if state == Cancel then
						self.moveVector = Vector3.zero
						return Sink
					elseif io.UserInputType ~= self.activeGamepad then
						return Pass
					end
					local at = io.Position
					self.moveVector = if at.Magnitude > 0.2 then Vector3.new(at.X, 0, -at.Y) else Vector3.zero
					return Sink
				end, false, self.CONTROL_ACTION_PRIORITY, Enum.KeyCode.Thumbstick1)
			end,
			Enable = function(self, on)
				on = on == true
				if on == self.enabled then
					return true
				end
				self.enabled, self.moveVector, self.isJumping = on, Vector3.zero, false
				if on then
					self.activeGamepad = self:GetHighestPriorityGamepad()
					self:BindContextActions()
					-- A stick already held over goes on being so, as a real one never rests.
					if self.activeGamepad ~= Enum.UserInputType.None then
						for _, io in input:GetGamepadState(self.activeGamepad) do
							if io.KeyCode == Enum.KeyCode.Thumbstick1 and io.Position.Magnitude > 0.2 then
								self.moveVector = Vector3.new(io.Position.X, 0, -io.Position.Y)
							end
						end
					end
				else
					self.activeGamepad = Enum.UserInputType.None
					actions:UnbindAction("moveThumbstick")
					actions:UnbindAction("jumpAction")
				end
				return true
			end,
		})
		function Class.new()
			return setmetatable({
				CONTROL_ACTION_PRIORITY = MEDIUM,
				enabled = false,
				moveVector = Vector3.zero,
				moveVectorIsCameraRelative = true,
				isJumping = false,
				activeGamepad = Enum.UserInputType.None,
			}, Class)
		end
		return Class
	end
	-- What the touch controls answer, which src/clients.luau runs.
	local function touch()
		local Class = methodsOf(class(), {
			Enable = function(self, on)
				self.enabled = on == true
				if not on then
					self.moveVector, self.isJumping = Vector3.zero, false
				end
				return true
			end,
		})
		function Class.new()
			return setmetatable(
				{ enabled = false, moveVector = Vector3.zero, moveVectorIsCameraRelative = true, isJumping = false },
				Class
			)
		end
		return Class
	end
	-- In a VehicleSeat the arrow keys steer too, and a gamepad's triggers drive.
	local function vehicle(world)
		local actions = world:GetService("ContextActionService")
		local BINDS = {
			{ "throttleAccel", "OnThrottleAccel", Enum.KeyCode.ButtonR2 },
			{ "throttleDeccel", "OnThrottleDeccel", Enum.KeyCode.ButtonL2 },
			{ "arrowSteerRight", "OnSteerRight", Enum.KeyCode.Right },
			{ "arrowSteerLeft", "OnSteerLeft", Enum.KeyCode.Left },
		}
		local Class = {}
		Class.__index = Class
		local function hears(key, way, sum)
			return function(self, _, state)
				self[key] = if state == Begin then way else 0
				self[sum](self)
			end
		end
		methodsOf(Class, {
			OnThrottleAccel = hears("acceleration", -1, "ComputeThrottle"),
			OnThrottleDeccel = hears("decceleration", 1, "ComputeThrottle"),
			OnSteerRight = hears("turningRight", 1, "ComputeSteer"),
			OnSteerLeft = hears("turningLeft", -1, "ComputeSteer"),
			SetupAutoPilot = function(self)
				self.autoPilot.MaxSpeed, self.autoPilot.MaxSteeringAngle = 0, 0
			end,
			Update = function(self, move, _, gamepad)
				if not self.enabled then
					return move, false
				end
				return if gamepad then move + Vector3.new(self.steer, 0, self.throttle) else move, true
			end,
			ComputeThrottle = function(self)
				self.throttle = self.acceleration + self.decceleration
			end,
			ComputeSteer = function(self)
				self.steer = self.turningLeft + self.turningRight
			end,
			BindContextActions = function(self)
				for _, bind in BINDS do
					actions:BindActionAtPriority(bind[1], function(...)
						self[bind[2]](self, ...)
						return Enum.ContextActionResult.Sink
					end, false, self.CONTROL_ACTION_PRIORITY, bind[3])
				end
			end,
			Enable = function(self, on)
				on = on == true
				if on == self.enabled then
					return
				end
				self.enabled = on
				self.acceleration, self.decceleration, self.turningLeft, self.turningRight = 0, 0, 0, 0
				self:ComputeThrottle()
				self:ComputeSteer()
				if on then
					self:BindContextActions()
				else
					for _, bind in BINDS do
						actions:UnbindAction(bind[1])
					end
				end
			end,
		})
		function Class.new()
			return setmetatable({
				CONTROL_ACTION_PRIORITY = MEDIUM,
				enabled = false,
				autoPilot = { MaxSpeed = 0, MaxSteeringAngle = 0 },
				vehicleMoveVector = Vector3.zero,
				acceleration = 0,
				decceleration = 0,
				turningLeft = 0,
				turningRight = 0,
				throttle = 0,
				steer = 0,
			}, Class)
		end
		return Class
	end

	-- What require(PlayerModule):GetControls() answers.
	function host.controlModule(c, choose, click)
		local world = c.game
		local player = c.forward[c.player]
		local Module = {}
		Module.__index = Module
		local kinds = {
			keyboard = keyboard(world),
			click = clicker(world, click),
			gamepad = gamepad(world),
			touch = touch(),
		}
		-- One that is not there says so.
		for _, name in {
			"CreateTouchGuiContainer",
			"SelectComputerMovementModule",
			"SelectTouchModule",
			"SwitchToController",
			"UpdateTouchGuiVisibility",
		} do
			Module[name] = function()
				error(`rbx-headless's own PlayerModule has no {name}`, 2)
			end
		end
		function Module.new()
			local self = setmetatable({}, Module)
			self.controlsEnabled = true
			self.controllers = {}
			self.inputMoveVector = Vector3.zero
			self.currentTorsoAngle = 0
			self.moveFunction = player.Move
			self.vehicleController = vehicle(world).new()
			self.playerGui = player:FindFirstChildOfClass("PlayerGui")
			return self
		end
		-- The controller of a kind, made when it is first asked for.
		function host.controllerOf(self, kind)
			local Class = kinds[kind]
			if not Class then
				return nil, nil
			end
			self.controllers[Class] = self.controllers[Class] or Class.new()
			return self.controllers[Class], Class
		end
		function Module:GetActiveController()
			return self.activeController
		end
		function Module:GetClickToMoveController()
			return (host.controllerOf(self, "click"))
		end
		function Module:GetMoveVector()
			return if self.activeController then self.activeController:GetMoveVector() else Vector3.zero
		end
		function Module:Enable(on)
			on = on ~= false
			self.controlsEnabled = on
			if not self.activeController then
				return
			end
			self.activeController:Enable(on)
			if not on then
				self.moveFunction(player, Vector3.zero, true)
			end
		end
		function Module:Disable()
			self:Enable(false)
		end
		function Module:GetEstimatedVRTorsoFrame()
			return CFrame.identity
		end
		function Module:updateVRMoveVector(move)
			return move
		end
		function Module:calculateRawMoveVector(_, move)
			local camera = world:GetService("Workspace").CurrentCamera
			if not camera then
				return move
			end
			-- The camera's heading, from its back vector.
			local _, _, _, r00, r01, r02, _, _, r12, _, _, r22 = camera.CFrame:GetComponents()
			local cosine, sine = r22, r02
			if r12 >= 1 or r12 <= -1 then
				cosine, sine = r00, -r01 * math.sign(r12)
			end
			local norm = math.sqrt(cosine * cosine + sine * sine)
			return Vector3.new((cosine * move.X + sine * move.Z) / norm, 0, (cosine * move.Z - sine * move.X) / norm)
		end
		function Module:OnHumanoidSeated(on, seat)
			self.vehicleController:Enable(on == true and seat ~= nil and seat:IsA("VehicleSeat"))
		end
		function Module:OnCharacterAdded(character)
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			if humanoid == self.humanoid then
				return
			end
			if self.humanoidSeatedConn then
				self.humanoidSeatedConn:Disconnect()
				self.humanoidSeatedConn = nil
			end
			self.humanoid = humanoid
			if humanoid then
				self.humanoidSeatedConn = humanoid.Seated:Connect(function(on, seat)
					self:OnHumanoidSeated(on, seat)
				end)
			end
		end
		function Module:OnCharacterRemoving()
			self.humanoid = nil
		end
		-- Takes the controller for how the player plays now.
		function Module:UpdateMovementMode()
			local controller, Class = host.controllerOf(self, choose())
			if controller ~= self.activeController then
				if self.activeController then
					self.activeController:Enable(false)
				end
				self.activeController, self.activeControlModule = controller, Class
				if controller and self.controlsEnabled then
					controller:Enable(true)
				end
			end
		end
		Module.UpdateActiveControlModuleEnabled = Module.UpdateMovementMode
		return Module.new()
	end
end
