# Parity with Roblox

rbx-headless simulates the parts of the Roblox engine that logic tests need. This page tracks how close it is to Roblox in two ways:

- **API coverage**, measured on every `cargo test`: which of the methods, events, callbacks and properties Roblox gives game scripts, on every class, exist in the simulator, along with every datatype, enum item, Luau library and global.
- **System behavior**, maintained by hand: how faithfully each engine system behaves, and what it leaves out.

What still comes out differently from Studio, and what to check there, is in [differences.md](differences.md).

## How to read the coverage numbers

- *Available* means the member exists on a live object of that class in the simulator. A method can be called, an event connected, a callback assigned, or a property read. It does not mean the behavior matches Roblox; the system table below covers that.
- A member Studio has but Roblox has not turned on counts as available when the simulator raises the same error, or does the same nothing, as Studio did. Classes no script can get an object of are listed apart and not counted, and the test checks that asking for one raises Roblox's error.
- Most readable properties come from the instance model's reflection data and return a default value the simulator never updates. They are reported separately and left out of the headline figure.
- Datatypes and the Roblox globals are counted the same way, in a second headline figure. A datatype's constants, constructors and functions are looked up on its global table, such as `Vector3.new`, and its properties and methods on a value. Every datatype the reference documents counts. [`tests/parity/datatypes.json`](../tests/parity/datatypes.json) says how to make a value of each.
- The baseline is every member of every class in Studio's own API dump that a game Script can use, so nothing is left out by not being on a list. Members whose read or call security is not None, NotScriptable properties, and members and classes that a capability closes to game scripts (plugins', the debugger's and Roblox's own) are left out by rule, and those classes are listed at the end. The few members Roblox's reference calls Studio-only are in [`tests/parity/excluded.json`](../tests/parity/excluded.json). Deprecated members have a figure of their own.
- A class the simulator cannot make an object of still counts, with every member missing. [`tests/parity/classes.json`](../tests/parity/classes.json) only says how to make each object.
- Until 2026-12-22 the baseline came from a hand-kept list of classes, 437 at the end, and from the reference, which leaves some members out. It read 97% then. The same simulator measures 88% against everything.
- When Roblox ships a new Studio release, `tests/parity/refresh.py` adds what it brought, which can lower the figures.

## Systems

| System | Status | What works, and what is missing |
| --- | --- | --- |
| Script runtime | Simulated | Server Scripts, LocalScripts and ModuleScripts start as in Play, in a DataModel that has the services Studio creates for a place. `require` takes an instance or a `./`, `../`, `@self/` or `@game/` path. `task`, `wait`, Heartbeat, `os.clock` and `DateTime` run on a virtual 60 Hz clock. Local time is UTC and dates format in en-us for every locale. `IsStudio()` returns true unless you pass `--no-studio`. Each DataModel keeps an output log of prints, warnings, LogService's structured messages and Loggers, and an error that ends a thread fires ScriptContext.Error and, by default, fails the test. Actors get their own module cache, `_G` and `shared`, and parallel phases run in order on the virtual clock, with property writes and tree changes refused while desynchronized. SharedTable and SharedTableRegistry. RunService's fixed-step bindings run at their StepFrequency; prediction status follows `PredictionMode` and the local character's distance, and clients never mispredict, so nothing is rolled back or resimulated. Game code follows each tracked member's thread safety in a parallel phase and its simulation access in functions bound with BindToSimulation, from the API reference. Errors a script catches are strings with Studio's wording, property writes convert, clamp and refuse values as Studio does, methods convert and check every argument against the engine's own parameter lists, `Instance.new` makes only the classes scripts can create, and a destroyed instance stays readable with its Parent locked. `loadstring` runs with the script's globals and, in game scripts, needs LoadStringEnabled. Datatypes print, build and refuse arguments as in Studio. Attributes hold instances as InstanceHandles. Differences: errors from Vector3 methods such as `Dot` come without Studio's `script:line` prefix, and a few properties Studio closes to game scripts stay readable so that tests can set them. Missing: true concurrency. |
| Clients and replication | Simulated | Each player has its own DataModel, module cache and `_G`. Server changes to the tree, names, attributes, tags and every property a script writes, services' included, reach clients in the next frame in tests as in Play, in the order the server first made them, with new instances one by one and remote messages in between, and a client that starts later copies each service's saved properties. References point at each client's own copies. A one-way network latency from `--network-latency` or `headless.latency` delays replication. `GetNetworkPing` returns its round trip. With StreamingEnabled, clients hold the 64-stud regions around each player's foci as Studio does, with its rules for models, mechanisms, joints and stream-out, at once or at the rate `headless.streamingRate` sets, and StreamingIntegrityMode pauses set GameplayPaused and hold the character still. A test can mark a client low on memory, which streams out the regions beyond StreamingMinRadius. Clients simulate the parts they make and the characters and loose parts they own, by the world as they changed it, terrain included. |
| Remote events and functions | Simulated | RemoteEvent, UnreliableRemoteEvent, RemoteFunction, BindableEvent and BindableFunction. Messages cross in the next frame, in one order with the server's other changes. They wait for a listener or callback, up to 256 per remote. Tables and buffers are copied, functions arrive as nil, other keys as strings and instances are mapped to each side's copy. Unreliable messages are dropped past 1000 bytes (an estimate of Roblox's encoding), with nothing connected, past the client rate limit and at a seeded loss rate; reliable client messages past about 500 a second wait their turn. Network latency delays messages one way and invocations both ways. |
| DataStores | Partial | Standard and ordered stores, Roblox's key and value checks and error codes, UpdateAsync, and budgets, outages, latency and seeded faults. Each request type has Roblox's default limit per server, or the one `SetRateLimitForRequestType` sets, and requests past it queue and drop as Roblox's do, with a setting to turn the defaults off. MessagingService and MemoryStoreService work within the worker; fixtures stand in for other servers' messages and subscribers, a delivery delay can be set, and memory store updates retry when another request changes their key. Versions, key info, UserIds and metadata, key and data store listing, all-scopes stores, and ordered `BatchGetAsync`. Standard GetAsync caches keys for 4 seconds per store object, and `UseCache` false skips the cache; ordered stores do not cache. Versions expire 30 days after they are replaced, and memory stores take Roblox's structure, partition and key limits, with a fixture for other servers' users. Each key has Roblox's 25 MB a minute of reads and 4 MB of writes, counted on this server, and values have the 4 MB limit. |
| Players and characters | Partial | Joins, leaves, respawns that refill the Backpack and reset the PlayerGui, teams, tools held in the right hand and a generated R15 rig of Studio's default body, reshaped by the description's scales as Roblox's Rthro scaling specification gives and standing on the HipHeight Studio presets for it, whose Humanoid starts with StarterPlayer's character settings. Standing characters hold their root half its height plus HipHeight above the floor. Humanoids walk, jump, fall, climb steps, TrussParts and ladders, swim in terrain water, walk up and stand on slopes up to their MaxSlopeAngle and slide down steeper ones, sit on seats they touch and ride them, drive a VehicleSeat's Throttle and Steer from the occupant's controls, and states can be disabled. Animation tracks keep their playback state and, with a fixture, fire keyframe, marker, loop and stop events on the virtual clock and pose joints and bones by priority and weight, through Humanoids or AnimationControllers, moving the limbs, held tools and accessories. Animation curves sample as Studio does. HumanoidDescription emotes, accessory lists and AccessoryDescriptions with their applied accessories, `ApplyDescriptionAsync` coloring the rig and caching the description, and user avatars and outfits from fixtures, which characters spawn with. Avatar rules are validated. Accessories attach to matching character attachments, limbs report their body part and fire `Humanoid.Touched`, and `Player:Move` walks the character. Ragdoll, FallingDown and GettingUp hold the humanoid and time out as Roblox documents, and `ApplyJointVelocities` passes velocities through loose motors. Descriptions load accessories, clothing, faces and body scales from asset fixtures onto the rig's attachments. Avatar body, collision, accessory and clothing rules apply as Roblox documents, body part overrides included, except the layered clothing limit. Rigs have Roblox's joints: Motor6Ds, or under the avatar joint upgrade AnimationConstraints, ball sockets and no-collision pairs. Dead characters break apart, or ragdoll without BreakJointsOnDeath, and Physics-state characters fall as bodies. Body part and animation assets load from fixtures. Animation rules set AllowCustomAnimations and override the clips of the character's Animate script. Non-kinematic AnimationConstraints drive bodies, such as the limbs of a Physics-state character. IKControls pose their chains toward their targets after the animations, with smoothing, weights and poles; Roblox does not document its solver, so the bends of longer chains can differ. A living character's limbs that no rigid joint holds hang from it on their constraints as bodies, or are driven by non-kinematic AnimationConstraints, while it walks, and constraints from a character's parts drag bodies. Characters load in Studio's order of signals, from the avatar or StarterPlayer's StarterCharacter, and spawn on a random enabled SpawnLocation open to their team, or their RespawnLocation, at the place Studio puts them, and spawns with AllowTeamChangeOnTouch change the team of players who touch them. A spawn gives the character a ForceField for its Duration, and TakeDamage spares protected humanoids. In Play, characters get Roblox's default Animate and Health scripts: Animate plays the default animations by state on the owning client, and Health regenerates. Owning clients move their characters through Move, MoveTo, Jump and ChangeState. A LocalScript's writes to its own character's movement properties move it. A Humanoid with EvaluateStateMachine false leaves its character to physics and its ControllerManager. R6 and R15 characters follow the game's avatar type. |
| Physics and spatial queries | Partial | Conveyor belts, turntables and platforms that scripts move carry, push and throw loose parts and characters. Terrain water lifts and slows parts and swimmers by their shape. Raycast, Spherecast, Blockcast, Shapecast, GetPartsInPart and touching checks on a spatial index, in the Workspace and in WorldModels, the older ray and Region3 queries, plus collision groups by name and by ID, touch events, character movement, rigid-body dynamics for loose assemblies on Rapier, with adaptive stepping and impacts fitted to recordings from Studio (falling, collisions, rest, velocities and impulses), characters and loose bodies pushing each other by their masses, characters pushing each other by their masses through the character controller, characters weighing on the bodies they stand on, hinge, prismatic, cylindrical, universal, plane, ball socket, rope, rod, spring and torsion spring constraints with motors, servos and limits, NoCollisionConstraint pairs, non-kinematic AnimationConstraints driving bodies toward their Transform by their strengths, damping and force limits, the VectorForce, Torque, LineForce, LinearVelocity, AngularVelocity, AlignPosition and AlignOrientation movers, the older body movers and RocketPropulsion with the forces Studio showed, all of them but LineForce on characters too, impulses on characters, joint and constraint listings, surface joints with `JoinToOutsiders` and `MakeJoints`, closest surface points, Resize and collision summaries, controller sensors for floors, ladders and water, sensors for air density, wind and fluid forces, those forces on moving bodies and characters, and ControllerManagers moving their RootPart with ground, air, climb and swim controllers. Assemblies follow enabled rigid joints, and their root part follows Roblox's precedence; Roblox does not document the size multipliers for seats, HumanoidRootParts and Torsos, so here those kinds always outrank size. Explosions hit parts, break joints, kill characters without a ForceField and carve craters in terrain cells and Fill primitives. Solid modeling, through GeometryService and BasePart, leaves exact solids that queries, characters and bodies meet, and `SubstituteGeometry` swaps in another operation's. A part's mass follows its shape and density. Explosions push the parts they hit by Studio's measured impulse. VehicleSeats drive, steer and brake wheels on legacy hinges by the law Studio showed, and the legacy motors turn by their surfaces' inputs. `FragmentAsync` breaks parts into MeshParts that collide as their shape. Unions and MeshParts saved in the place collide as the hulls Studio saved with them, and solid modeling works on the operations saved in a union. Missing: the geometry of MeshParts without saved physics data, or saved in a format other than version 8, which are boxes. Small parts thrown at a character's legs do not always deflect as in Studio, and a step down starts a little slower. |
| Terrain | Partial | Fill operations, FillRegion, ReplaceMaterial, cell conversions, 4-stud ReadVoxels, WriteVoxels and their channel forms, material slots, cell counts and region copies, on terrain saved in the place and edits made during the session. Cells hold water alongside a partial solid, as shorelines do. The surface that rays, casts, parts, characters and paths meet is Studio's, material by material, and fills write the voxels Studio's do. Each client has a terrain of its own, which its scripts can change, the server's edits overwrite and streaming loads in part. Places saved with Expanded Terrain load theirs too, unless it is kept in an uploaded asset. |
| Navigation | Partial | PathfindingService paths over the polygon mesh Studio builds, with its choice of route, corners, jumps, costs, links and climbs, `FindPathAsync` and stacked floors. Smooth terrain has the same mesh in all but a few spots. Paths report blocking and unblocking obstacles, checked four times a second. Costs by material and modifier label, PassThrough modifiers and PathfindingLinks with Custom waypoints. `AgentCanClimb` climbs TrussParts, upward only, with Climb waypoints. Paths are Path instances, with a read-only Status. |
| Input and UI | Partial | Synthetic keys, mouse buttons and gamepads (`headless.key`, `headless.gamepad`) and the UserInputService queries over them, ContextActionService priorities, action info, InputActions with their bindings, contexts, priorities and sinking, touch buttons on TouchEnabled clients and BindActivate tool activation, ProximityPrompt holds, triggers, and prompts and indicators shown by distance (`headless.prompt`, `InputHoldBegin`), ClickDetector clicks, right clicks and hovers from the mouse and touch by MaxActivationDistance and the deepest detector, HandleAdornment, Handles and ArcHandles hovers, presses and drags from the mouse and touch over their shapes, DragDetector drags from the mouse and touch with every drag style, limits, constraint functions, permissions and response style, UIDragDetector drags and older Draggable ones of GUI objects, and GUI layout and text sizes measured against Studio, including list, grid, page and table layouts, scrolling canvases that the mouse wheel scrolls, and `GetTextBoundsAsync`, below a top bar and within device safe areas from a fixture. Font family details come from a fixture. TextBox focus from `CaptureFocus` and `ReleaseFocus`. TextBoxes focus by clicks and taps too, and keys edit them. Mouse buttons, movement and the wheel reach GUI buttons and objects under the mouse (`headless.moveMouse`, `headless.wheel`) in Studio's order, InputObjects are Instances that change as they are used, and `GetGuiObjectsAtPosition` hit-tests the layout. `Player:GetMouse()` reads the camera's ray through the mouse for Hit, Target, Origin, UnitRay and TargetSurface, and fires its button, wheel, Move and Idle events. Fingers reach the GUI and their taps, long presses, pans, pinches, rotations and swipes are recognized as in Studio (`VirtualInput:SendTouch`, `headless.tap`, `headless.gesture`), they scroll ScrollingFrames, trackpad pointer actions (`headless.trackpad`) and device sensors (`headless.motion`). Gamepad GUI navigation and selection groups. Haptic motors on client gamepads, with support from a fixture, and HapticEffects with custom waveforms. VirtualInput on a client, and VR head and hand readings from a fixture with recentering, device camera views of the character from a fixture on touch clients, VR settings from a fixture, touchpad modes and navigation requests. BillboardGuis measure their CurrentDistance from the camera by DistanceStep, particle emitters keep their live particles, beams their texture cycle and trails their segments. StyleSheets, StyleRules, tokens and derived sheets style linked GUI for `GetStyled`, its change signals and the estimated layout, transitions animate styled values on the virtual clock, and StyleQuery conditions turn `@` selectors on and off. In Play the default keyboard and gamepad controls walk and jump the local character, click-to-move walks it to a right-clicked or tapped point along a path, the touch controls' dynamic and classic thumbsticks and jump button walk and jump it on touch clients, and PreferredInput follows the last device used and the devices a client has, Touch on a touch-only client. The on-screen keyboard shows while a TextBox is focused on a touch-only client, and screen orientation follows the viewport. Each client's camera starts Custom, follows the local character's Humanoid, and in Play the default camera keeps it behind the subject at the zoom distance, with render step bindings in priority order. The default camera turns and zooms with the mouse, the arrow and I and O keys, the right thumbstick (`headless.thumbstick`) and touches, zooms in front of parts or fades them by DevCameraOcclusionMode, locks the mouse over the shoulder with Shift, and follows each CameraType and camera movement mode as Roblox's camera scripts do. In the CameraToggle mode a right-click toggles between free rotation and rotation locked to the mouse, and VehicleSeat subjects get Roblox's vehicle camera. `TweenPosition`, `TweenSize` and `TweenSizeAndPosition` move GUI objects as Studio's do. The estimated layout applies UIPadding, UIScale, the size, aspect ratio and text size constraints, AutomaticSize, list flex and table layouts. |
| Tweens and sound | Partial | Tween instances with Roblox's PlaybackState lifecycle, Pause, repeats, reverses, conflict cancellation, `TweenService:GetValue` and `SmoothDamp`, for every easing style. DelayTime runs before each playback; Roblox does not document whether it also runs before the reverse. Sounds with a length, from their file or `headless.soundLengths`, play on the virtual clock on every side, firing Played, Paused, Resumed, Stopped, Ended and DidLoop, within PlaybackRegion and LoopRegion when PlaybackRegionsEnabled is on. AudioPlayers load, play, loop and schedule Play and Stop on the mixer clock the same way, and VideoFrames and VideoPlayers load, play, pause, loop and end on the virtual clock from `headless.videos`. AudioTextToSpeech loads speech whose length a fixture gives and plays it the same way, and AudioRecorders record for up to 60 seconds into content AudioPlayers play. Wires connect audio pins, and emitters' audibility to listeners follows their attenuation curves and modes. AudioFilters report their frequency response as Studio computes it. AudioAnalyzers measure levels and spectra on clients, as Studio does, from what the wires carry. AudioSpeechToText detects voices and transcribes what transcript fixtures say each source says, along the same wires, on clients, in recordings of up to 10 seconds. `headless.record` and `record_sound` mix what a player hears: [Sound](guide.md#sound). |
| Platform services | Partial | HttpService, secrets and policy fixtures, local InsertService models, asset versions and free assets, AssetService place, bundle, audio and package lookups, audio search, asset loads, mesh parts, editable images and meshes, wrap texture transfers between a mesh and its cage, and recorded uploads and place saves, MarketplaceService purchase, subscription and bundle prompts, receipts and local product data, analytics counters, and ContentProvider preloads and fetch statuses from fixtures. Text filtering through a local word list, badges, groups with allies, enemies and join prompts, player segments, brand projects, bans and experience configs. Teleports through TeleportService, by its older methods too, are recorded, and teleported players leave, with results from a test fixture. TextChatService delivers messages between clients with filtering, commands and delivery callbacks. LocalizationTables and Translators work on table entries and a cloud table fixture, formatting numbers and dates in en-us for every locale. MatchmakingService keeps server attributes from a fixture. RecommendationService items and events, ModerationService reviews and IntegrityService's device trust callback come from fixtures; Roblox's recommendation ranking is not modelled. CaptureService takes screenshots and videos and keeps each player's gallery, with prompts and uploads from a fixture. CommerceService product info and purchase prompts come from a fixture, granting bundled items and developer products. GenerationService meshes and models and TextGenerator replies come from fixtures. AvatarCreationService returns Roblox's UGC validation rules and answers creation prompts, avatar generation and auto-setup from a fixture. AvatarEditorService answers catalog, inventory, favorite, outfit and avatar rules queries from fixtures, with Roblox's request limit, and its prompts from a test fixture that saves avatars, outfits and favorites. Missing: social features beyond user, friend, presence, invite, call, link sharing, party, experience event and thumbnail lookups (which come from fixtures) and real purchases. |
| Rendering and audio | Partial | `headless.screenshot` and `take_screenshot` draw a player's ScreenGuis, Roblox's own interface over them and the world behind them as Studio does: [what is drawn](guide.md#screenshots). `headless.record` and `record_sound` mix what a player hears into an audio file: [what is heard](guide.md#sound). What still differs is item 665. [Native recording](native.md) captures a real Studio Play session. |

See [simulation](simulation.md), [Play](play.md) and the [guide](guide.md) for details of each system.

## Roadmap

Features are added in this order, up to ten per run, in runs that repeat until parity is complete. The order puts first what real games call most: APIs that game code uses at startup or in its main loop, where a missing member stops the script; then online services that a test can stand in for with local fixtures; then rarely used or cosmetic APIs. When a feature lands, its box is checked and the pull request is linked. When fewer than ten remain, the next gaps from the coverage lists below are ranked the same way and added.

After the API gaps, the work moves to behavior: each "Missing" entry in the system table above becomes a roadmap item, ranked the same way. Rendering and audio output are part of it since 2026-12-23.

1. [x] **Teams.** (#21) `Teams:GetTeams`, `Team:GetPlayers`, `Team.PlayerAdded` and `Team.PlayerRemoved`, kept in step with `Player.Team`. Team games sort players at startup.
2. [x] **Kicking players.** (#21) `Player:Kick` removes the player the way a leave does and records the reason. Anti-cheat and shutdown code call it.
3. [x] **Animation events.** (#21) `AnimationTrack.Stopped`, `Ended`, `DidLoop`, `KeyframeReached` and `GetMarkerReachedSignal`, `Animator.AnimationPlayed`, `Humanoid:GetPlayingAnimationTracks` and `Humanoid.AnimationPlayed`, on the virtual clock. Combat code times hits from them.
4. [x] **Tools.** (#21) `Humanoid:EquipTool`, `Humanoid:UnequipTools`, `Tool:Activate` and `Tool:Deactivate`, firing Equipped, Unequipped, Activated and Deactivated.
5. [x] **Text filtering.** (#21) `TextService:FilterStringAsync` and its filter result, `Chat:FilterStringAsync` and `Chat:FilterStringForBroadcast`. Text passes through unless a test supplies filtered words. Pet names and signs must be filtered.
6. [x] **Badges.** (#21) `BadgeService:AwardBadgeAsync`, `UserHasBadgeAsync`, `GetBadgeInfoAsync` and `GetUserBadgesAsync`, kept per worker with test fixtures.
7. [x] **Purchase prompts.** (#21) `MarketplaceService:PromptProductPurchase`, `PromptGamePassPurchase` and `PromptPurchase` with outcomes a test controls, firing the Finished events and ProcessReceipt. Also `PlayerOwnsAssetAsync` and `GetDeveloperProductsAsync`.
8. [x] **Impulses and mass.** (#21) `BasePart:ApplyImpulse`, `ApplyImpulseAtPosition`, `ApplyAngularImpulse`, `GetMass`, `GetRootPart`, `IsGrounded` and `GetTouchingParts`. Knockback and hitboxes use them.
9. [x] **Block and shape casts.** (#21) `WorldRoot:Blockcast`, `Shapecast` and `ArePartsTouchingOthers`, plus the collision group methods on WorldRoot.
10. [x] **Groups.** (#21) `Player:IsInGroupAsync`, `GroupService:GetGroupsAsync`, `GetGroupInfoAsync` and `GetRolesInGroupAsync`, from fixtures. Admin and rank checks use them.
11. [x] **Dates and missing globals.** (#23) `DateTime` (`now`, `fromUnixTimestamp`, `fromIsoDate`, `ToIsoDate`, `FormatLocalTime`, `ToUniversalTime` and the rest), `Instance.fromExisting`, `settings()`, `UserSettings()` and `PathWaypoint.new`. Daily rewards and cooldowns use `DateTime`, and a missing global stops the script.
12. [x] **Track datatypes and globals.** (#23) Extend the parity tracker to the [datatypes](https://create.roblox.com/docs/reference/engine/datatypes) and [globals](https://create.roblox.com/docs/reference/engine/globals/RobloxGlobals), so their constructors, methods and properties count toward coverage, then add their gaps to this roadmap.
13. [x] **Teleports.** (#23) `TeleportService:TeleportAsync`, `Teleport`, `GetLocalPlayerTeleportData`, `SetTeleportSetting` and `GetTeleportSetting`. Teleports are recorded for assertions and the player leaves.
14. [x] **HTTP requests.** (#23) `HttpService:RequestAsync` and `UrlEncode`, through the existing HTTP fixture.
15. [x] **User lookups.** (#23) `Players:GetUserIdFromNameAsync`, `GetUserThumbnailAsync` and `GetFriendsAsync`, and `Player:IsFriendsWithAsync`, deterministic or from fixtures.
16. [x] **Moving models.** (#23) `Model:MoveTo`, `TranslateBy` and `BreakJoints`, and `Instance:FindFirstDescendant`.
17. [x] **Time of day.** (#23) `Lighting:GetMinutesAfterMidnight`, `SetMinutesAfterMidnight`, `GetMoonPhase`, `GetMoonDirection` and `LightingChanged`.
18. [x] **Cross-server messages.** (#23) `MessagingService:PublishAsync` and `SubscribeAsync`, delivered within the worker.
19. [x] **Memory stores.** (#23) `MemoryStoreService:GetSortedMap`, `GetQueue` and `GetHashMap`, with expiry on the virtual clock.
20. [x] **Mobile action buttons.** (#23) `ContextActionService:SetTitle`, `SetImage`, `SetPosition`, `SetDescription`, `GetButton`, `GetBoundActionInfo`, `GetAllBoundActionInfo`, `UnbindAllActions`, `BindActivate` and `UnbindActivate`.
21. [x] **Datatype methods.** (#24) The CFrame, Vector3, Vector2, Color3, UDim2 and BrickColor members the simulator lacks: the lowercase forms such as `CFrame:toWorldSpace`, `inverse` and `lerp`, `Vector3:lerp` and `isClose`, `Vector3.FromAxis`, `FromNormalId`, `max` and `min`, `Vector2.max` and `min`, `Color3:lerp` and `toHSV`, `UDim2:lerp`, `BrickColor.New` and `Random`, and the lowercase int16 components. Older scripts and libraries call them every frame.
22. [x] **Raycast and overlap parameters.** (#24) `RaycastParams:AddToFilter`, `IgnoreWater`, `BruteForceAllSlow`, `Margin` and `SizeGradient`, `OverlapParams:AddToFilter`, `BruteForceAllSlow` and `Tolerance`, and the `IncludeInstances` and `ExcludeInstances` filters. Hit detection builds these every frame.
23. [x] **Input queries.** (#24) `UserInputService:GetKeysPressed`, `IsMouseButtonPressed`, `GetMouseButtonsPressed`, `GetStringForKeyCode`, `GetConnectedGamepads`, `GetGamepadConnected`, `IsGamepadButtonDown` and `GetGamepadState`.
24. [x] **Text box focus.** (#24) `TextBox:CaptureFocus` and `ReleaseFocus`, firing Focused and FocusLost.
25. [x] **Tween and sound controls.** (#24) `TweenBase:Pause`, `TweenService:GetValue`, and `Sound.Paused`, `Resumed` and `DidLoop`.
26. [x] **Repeating tweens.** (#24) `TweenInfo.RepeatCount` and `Reverses`, played by TweenService. Menus and pickups loop tweens.
27. [x] **DataStore listing and versions.** (#24) `ListKeysAsync`, `ListDataStoresAsync`, `GetVersionAsync`, `ListVersionsAsync`, `BatchGetAsync` and `GetGlobalDataStore`, and `DataStoreKeyInfo` from GetAsync.
28. [x] **Tag events.** (#24) `CollectionService:GetAllTags`, `TagAdded` and `TagRemoved`.
29. [x] **Progression analytics.** (#24) `AnalyticsService:LogProgressionEvent` and its Start, Complete and Fail variants, and `LogJourneyEvent`.
30. [x] **Avatar descriptions.** (#24) `Humanoid:ApplyDescriptionAsync` and `GetAppliedDescription`, HumanoidDescription accessories and emotes, and `Players:GetHumanoidDescriptionFromUserIdAsync`.
31. [x] **Text chat.** (#25) TextChatService `MessageReceived`, `SendingMessage`, `OnIncomingMessage` and `CanUserChatAsync`, and sending through a TextChannel.
32. [x] **Camera and terrain helpers.** (#25) `Camera:GetPartsObscuringTarget`, `GetRoll` and `SetRoll`, and `Terrain:WorldToCell`, `CellCenterToWorld`, `FillRegion`, `FillWedge` and `ReplaceMaterial`.
33. [x] **Path events.** (#25) `Path.Blocked`, `Path.Unblocked` and `Path:CheckOcclusionAsync`.
34. [x] **Localization.** (#25) `LocalizationService:GetTranslatorForPlayerAsync`, `GetTranslatorForLocaleAsync` and `GetCountryRegionForPlayerAsync`.
35. [x] **Bans.** (#25) `Players:BanAsync`, `UnbanAsync` and `GetBanHistoryAsync`, with banned players refused when they join.
36. [x] **Secrets.** (#25) `HttpService:GetSecret` from a test fixture, and `Secret:AddPrefix` and `AddSuffix`, accepted by the HTTP methods without revealing the value.
37. [x] **Curve keys and 2D paths.** (#25) `FloatCurveKey`, `RotationCurveKey`, `ValueCurveKey` and `Path2DControlPoint`.
38. [x] **Catalog search and capabilities.** (#25) `CatalogSearchParams`, `SecurityCapabilities` and `Random:Clone`.
39. [x] **Game loading and frame steps.** (#25) `DataModel.Loaded`, `RunService.PreAnimation`, `RunService:IsRunMode` and `Player:HasAppearanceLoaded`. LocalScripts wait for the game to load at startup and step every frame.
40. [x] **Character accessories and limbs.** (#26) `Humanoid:GetAccessories`, `AddAccessory`, `RemoveAccessories`, `GetBodyPartR15`, `GetLimb`, `GetMoveVelocity` and `Humanoid.Touched`, `Player:Move` and `Animator:GetTrackByAnimationId`. Character setup and combat code call them.
41. [x] **Text bounds.** (#26) `TextService:GetTextBoundsAsync`, `GetTextSizeOffsetAsync` and `GetFamilyInfoAsync`, on the simulator's text size estimate. UI code sizes labels at startup.
42. [x] **Smoothing and camera framing.** (#26) `TweenService:SmoothDamp`, `Camera:ZoomToExtents` and `Camera.InterpolationFinished`. Camera scripts call them every frame.
43. [x] **Part joints and surfaces.** (#26) `BasePart:GetJoints`, `GetConnectedParts`, `GetNoCollisionConstraints`, `GetClosestPointOnSurface` and `Resize`, and `Attachment:GetConstraints`, from the joint and constraint instances in the tree. Building and vehicle games walk their welds.
44. [x] **Secondary mouse input on GUI.** (#26) `GuiButton.MouseButton2Down`, `MouseButton2Up` and `SecondaryActivated`, `GuiObject.MouseMoved`, `MouseWheelForward` and `MouseWheelBackward`, and `BasePlayerGui:GetGuiObjectsAtPosition`, driven by synthetic input and the estimated layout.
45. [x] **Streaming requests and persistent models.** (#26) `Player:RequestStreamAroundAsync`, `AddReplicationFocus` and `RemoveReplicationFocus`, `Model:AddPersistentPlayer`, `RemovePersistentPlayer` and `GetPersistentPlayers`, and `Workspace.PersistentLoaded`, with every instance streamed in, as now.
46. [x] **Friends and invites.** (#26) `Player:GetFriendsOnlineAsync`, `GetFriendsInServerAsync` and `GetFriendsWhoPlayedAsync`, and `SocialService:PromptGameInvite`, `CanSendGameInviteAsync` and `GameInvitePromptClosed`, from fixtures.
47. [x] **Subscriptions and bundles.** (#26) MarketplaceService's subscription methods (`GetSubscriptionProductInfoAsync`, `GetUserSubscriptionStatusAsync`, `GetUserSubscriptionDetailsAsync`, `GetUserSubscriptionPaymentHistoryAsync`, `PromptSubscriptionPurchase` and its Finished event) and `Players.UserSubscriptionStatusChanged`, `PlayerOwnsBundleAsync`, `PromptBundlePurchase` and `GetUsersPriceLevelsAsync`, from fixtures.
48. [x] **Group relations, segments and brand policy.** (#26) `GroupService:GetAlliesAsync`, `GetEnemiesAsync` and `PromptJoinAsync`, `AnalyticsService:GetPlayerSegmentsAsync` and `PolicyService:CanViewBrandProjectAsync`, from fixtures.
49. [x] **Place and asset lookups.** (#26) `AssetService:GetGamePlacesAsync`, `GetBundleDetailsAsync`, `GetAudioMetadataAsync` and `GetAssetIdsForPackageAsync`, and `InsertService:GetLatestAssetVersionAsync` and `LoadAssetVersion`, from fixtures.
50. [x] **Legacy chat.** (#27) `Chat:Chat`, `Chat.Chatted`, `RegisterChatCallback`, `InvokeChatCallback`, `CanUserChatAsync`, `CanUsersChatAsync` and `SetBubbleChatSettings`. NPC dialogue still calls `Chat:Chat`.
51. [x] **Text chat channels.** (#27) Team and whisper channels and the default chat commands that TextChatService creates, and TextChatCommand's `MatchMode` and `DeliverMessage` once the instance model has them. MatchMode came with the reflection data item.
52. [x] **Parallel Luau.** (#27) Actors, `Instance:GetActor`, `task.desynchronize` and `task.synchronize`, `RBXScriptSignal:ConnectParallel`, the parallel RunService bindings and SharedTable, run in order on the virtual clock. This is the first item from the Systems table. The parallel RunService bindings moved to the server authority item, since they extend `BindToSimulation` and `BindToAnimation`.
53. [x] **Reflection data.** (#27) Update the instance model's reflection database from Roblox version 741 to 751, which adds members such as `TextChatCommand.MatchMode` and `DeliverMessage` and `TeleportOptions.ForcePublicServer`, and renames the `DomainType` items. Commands then match by MatchMode, and the simulator's own stand-ins for those properties go.
54. [x] **User values.** (#27) The User datatype from `Player.User`, with `ToString` and `fromString`, accepted wherever a user ID is, and then `Player:GetFriendsInUniverseAsync`, which returns them. New code identifies users this way.
55. [x] **Receipt handlers.** (#27) `MarketplaceService:BindReceiptHandler` for developer product and Robux transfer receipts, with its filter, alongside ProcessReceipt, and `PromptRobuxTransferAsync`. Monetized games register them at startup.
56. [x] **Server authority bindings.** (#30) `RunService:BindToSimulation` and `BindToAnimation` at their StepFrequency on the virtual clock, their Parallel forms for Actors, and `IsResimulating`, `GetPredictionStatus`, `SetPredictionMode` and `Rollback` for clients that never mispredict. New games step their controllers from them.
57. [x] **Pathfinding by service.** (#27) `PathfindingService:FindPathAsync`, which older NPC code calls in its main loop.
58. [x] **Prompt holds and indicators.** (#28) ProximityPrompt `InputHoldBegin`, `InputHoldEnd`, `IndicatorShown` and `IndicatorHidden`, and ProximityPromptService `PromptTriggerEnded`, `IndicatorShown` and `IndicatorHidden`, from `headless.prompt` and the player's distance.
59. [x] **Character loading with descriptions.** (#28) `Player:LoadCharacterWithHumanoidDescriptionAsync`, `LoadCharacterWithAvatarRulesAsync`, `ClearCharacterAppearance` and `ClearCachedAvatarAppearance`, `Humanoid:ApplyAvatarRulesAsync`, and `Players:CreateHumanoidModelFromUserIdAsync`, `GetCharacterAppearanceInfoAsync` and `GetHumanoidDescriptionFromOutfitIdAsync`, from fixtures. Spawn code calls them.
60. [x] **Local tool events.** (#28) ContextActionService `LocalToolEquipped`, `LocalToolUnequipped` and `GetCurrentLocalToolIcon`.
61. [x] **Emotes and humanoid helpers.** (#28) `Humanoid:PlayEmoteAsync`, `GetRelativeVelocityAtFloor`, `ReplaceBodyPartR15`, `BuildRigFromAttachments`, `GetCanCollideOnDeath` and `Humanoid.Strafing`.
62. [x] **Keyframe times and animation parameters.** (#28) `AnimationTrack:GetTimeOfKeyframe`, `GetParameter`, `SetParameter` and `GetParameterDefaults`, from the animation fixture.
63. [x] **Server lifecycle events.** (#28) `DataModel.ServerRestartScheduled`, `ServerLowMemoryWarning` and `GraphicsQualityChangeRequest`, and `ServiceProvider.ServiceAdded` and `ServiceRemoving`, fired by test helpers or when a service is created.
64. [x] **Parties and experience events.** (#28) SocialService `GetPartyAsync`, `GetPlayersByPartyId`, `GetExperienceEventAsync`, `GetUpcomingExperienceEventsAsync`, `GetEventRsvpStatusAsync` and `PromptRsvpToEventAsync`, from fixtures.
65. [x] **Product ranking and other purchase prompts.** (#28) MarketplaceService `RankProductsAsync`, `RecommendTopProductsAsync`, `PromptBulkPurchase` and its Finished event, `PromptPremiumPurchaseFinished`, `PromptVIPServerPurchase`, `OpenShop` and `GetRobloxSubscriptionDetailsAsync`, from fixtures.
66. [x] **Touch gestures.** (#28) Synthetic touches that fire UserInputService's `TouchTapInWorld`, `TouchSwipe`, `TouchPan`, `TouchPinch`, `TouchRotate`, `TouchLongPress` and `TouchDrag`, and GuiObject's touch events, on TouchEnabled clients.
67. [x] **Gamepad navigation and selection.** (#28) UserInputService's navigation gamepad methods, `GamepadSupports`, `GetSupportedGamepadKeyCodes` and `GetImageForKeyCode`, GuiService's selection groups and `Select`, and `GuiBase2d.SelectionChanged`.
68. [x] **Shutdown event.** (#29) `ServiceProvider.Close` (`game.Close`), fired on the server as it shuts down, after the BindToClose callbacks, and on a client when its player leaves. Games connect it at startup to save data.
69. [x] **Chat display callbacks.** (#29) `TextChatService.OnChatWindowAdded` and `OnBubbleAdded`, run on a client when a message is about to show in its chat window or as a bubble. Chat customization assigns them at startup.
70. [x] **Core UI menus.** (#29) GuiService `SetInspectMenuEnabled`, `GetInspectMenuEnabled`, `InspectPlayerFromUserId`, `InspectPlayerFromHumanoidDescription`, `CloseInspectMenu`, `SetEmotesMenuOpen`, `GetEmotesMenuOpen`, `SetGameplayPausedNotificationEnabled` and `GetGameplayPausedNotificationEnabled`. Client startup code turns these menus off.
71. [x] **Top bar transparency.** (#29) PlayerGui `GetTopbarTransparency`, `SetTopbarTransparency` and `TopbarTransparencyChangedSignal`. HUD code sets it at startup. `GuiService:GetInsetArea` moved to the GUI insets item, since the simulator lays GUIs out with no top bar inset.
72. [x] **Physics stats.** (#29) Workspace `GetRealPhysicsFPS`, `GetPhysicsThrottling`, `GetNumAwakeParts` and `PGSIsEnabled`. Anti-cheat loops check the physics frame rate every second.
73. [x] **Pointer actions and device motion.** (#29) UserInputService `PointerAction` from the mouse wheel and trackpad gestures, and `GetDeviceAcceleration`, `GetDeviceGravity` and `GetDeviceRotation` with their Changed events, from synthetic sensor input. Camera and tilt controls read them every frame.
74. [x] **Explosions.** (#29) `Explosion.Hit` and an explosion's effects: it hits every part in its blast radius, breaks joints within its destroy radius, kills characters without a ForceField, and leaves the tree after a few seconds. Weapons create them in their main loop. This is the explosions entry of the Systems table.
75. [x] **Torque conversions and ownership mode.** (#29) BasePart `AngularAccelerationToTorque`, `TorqueToAngularAcceleration` and `GetNetworkOwnershipAuto`. Vehicle and spinning-part controllers call them every step.
76. [x] **Sound listener and mixer clock.** (#29) SoundService `SetListener`, `GetListener` and `GetMixerTime`.
77. [x] **Verified players and profiles.** (#29) `Player:IsVerified` and `Players:GetProfileConfigurationFromUserIdAsync`, from fixtures. Trading and ranked modes gate on verification when a player joins.
78. [x] **GUI insets.** (#30) The top bar and device safe areas: `GuiService:GetInsetArea` and `GetGuiInset`, ScreenGui `ScreenInsets` and `IgnoreGuiInset` in the estimated layout, and `TopbarInset`. HUD code places itself below the top bar at startup.
79. [x] **Notifications.** (#30) GuiService `SendNotification` and `DismissNotification`, with their button, display and dismiss callbacks, and a test helper to press a button. Studio now refuses both as not yet enabled, so since #75 they do so here.
80. [x] **Surface joints.** (#30) Workspace `JoinToOutsiders` and `UnjoinFromOutsiders`, welding parts to touching outsiders. Building games call them when a player places a part.
81. [x] **Terrain cell helpers.** (#30) Terrain `WorldToCellPreferEmpty`, `WorldToCellPreferSolid`, `CountCells`, `CopyRegion` and `PasteRegion`.
82. [x] **Voxel channels and material slots.** (#30) Terrain `ReadVoxelChannels`, `WriteVoxelChannels`, `GetMaterialSlot`, `SetMaterialSlot` and `ResetMaterialSlot`.
83. [x] **Translated filtering and table entries.** (#30) `TextService:FilterAndTranslateStringAsync`, and LocalizationService `GetTableEntries` and `GetCorescriptLocalizations`, from fixtures.
84. [x] **Roblox subscription prompts.** (#30) MarketplaceService `PromptRobloxSubscriptionPurchase`, `PromptRobloxSubscriptionPurchaseFinished` and `PromptCancelSubscription`, with outcomes a test controls.
85. [x] **Arriving teleport GUIs and experience details.** (#30) TeleportService `GetArrivingTeleportGui` and `PromptExperienceDetailsAsync`, from the teleport fixture.
86. [x] **Property defaults.** (#30) `Instance:IsPropertyModified` and `ResetPropertyToDefault`, from the instance model's defaults.
87. [x] **Part orientation and extents.** (#31) BasePart `Orientation` and `Rotation` read from and written to the CFrame, `ExtentsCFrame`, `ExtentsSize`, `CenterOfMass`, `CurrentPhysicalProperties`, `LocalTransparencyModifier` (on Explosion too), `ReceiveAge`, `ResizeIncrement` and `ResizeableFaces`, and `Model.WorldPivot`, with a new model pivoting on its bounding box until the pivot is set. Reading `part.Orientation` stops the script today, and spinners and doors read it every frame. PVInstance `Origin` and `Pivot Offset` are editor-only and leave the baseline.
88. [x] **Attachment frames.** (#31) Attachment `Position`, `Orientation`, `Axis`, `SecondaryAxis`, `WorldPosition`, `WorldCFrame`, `WorldOrientation`, `WorldAxis` and `WorldSecondaryAxis`, kept in step with `CFrame` through the parent part, bone or attachment. Beams, raycasts and effects read world positions every frame.
89. [x] **Bounce and Elastic easing.** (#31) TweenService plays and `GetValue` returns both styles with Roblox's curves. A tween with either style stops the script today, and menus use them. This is the easing entry of the Systems table.
90. [x] **Humanoid control properties.** (#31) `PlatformStand` holding the PlatformStanding state, `WalkToPoint` and `WalkToPart` set by `MoveTo` and followed as the part moves, `TargetPoint`, `CameraOffset` and `UsesAvatarCollider`. NPC and ragdoll code read and set them in its main loop.
91. [x] **Player camera and movement settings.** (#31) Player `CameraMode`, `CameraMinZoomDistance`, `CameraMaxZoomDistance`, `DevCameraOcclusionMode`, `DevComputerCameraMode`, `DevComputerMovementMode`, `DevTouchCameraMode`, `DevTouchMovementMode`, `DevEnableMouseLock`, `AutoJumpEnabled`, `HealthDisplayDistance`, `NameDisplayDistance`, `CanLoadCharacterAppearance` and `CharacterAppearanceId`, copied from StarterPlayer when the player joins. Startup code sets and reads them.
92. [x] **Text bounds and content.** (#31) TextLabel, TextButton and TextBox `TextBounds`, `TextFits`, `ContentText`, `LocalizedText`, `Font` and `OpenTypeFeaturesError`, and TextBox `CursorPosition` and `SelectionStart`, on the simulator's text size estimate. UI code sizes frames to `TextBounds` at startup.
93. [x] **Player presence and account details.** (#31) `Player.Presence`, moving from Loading to Connected when the client has loaded, and `AccountAge`, `HasVerifiedBadge`, `FollowUserId`, `AgeChecked`, `DeviceTrustLevel`, `GameplayPaused` and `FrustumStreaming`, from fixtures. Round code waits on Presence, and alt-account checks read AccountAge when a player joins.
94. [x] **Sound load state.** (#31) Sound `IsLoaded`, `IsPaused` and `PlaybackLoudness`. Audio code checks IsLoaded before waiting on Loaded.
95. [x] **Tool grip vectors.** (#31) Tool `GripPos`, `GripForward`, `GripRight` and `GripUp`, read from and written to `Grip`. Tools set them at startup.
96. [x] **Server details.** (#31) DataModel `PrivateServerOwnerId`, `ServerRegion` and `MatchmakingType`, from a fixture. VIP server commands check the owner at startup. `Genre` stays unreadable: Roblox documents it as broken and its reads may throw.
97. [x] **Camera fields of view.** (#32) Camera `DiagonalFieldOfView`, `MaxAxisFieldOfView` and `NearPlaneZ`, from `FieldOfView` and the viewport.
98. [x] **Accessibility and navigation settings.** (#32) GuiService `PreferredTextSize`, `PreferredTransparency`, `ReducedMotionEnabled`, `TouchControlsEnabled`, `GuiNavigationEnabled`, `AutoSelectGuiEnabled`, `CoreGuiNavigationEnabled` and `ViewportDisplaySize`, from device fixtures.
99. [x] **Screen orientation, mouse icon and on-screen keyboard.** (#32) PlayerGui `ScreenOrientation` and `CurrentScreenOrientation`, and UserInputService `MouseIcon`, `MouseIconContent`, `OnScreenKeyboardPosition`, `OnScreenKeyboardSize` and `OnScreenKeyboardVisible`.
100. [x] **GUI rotation and state.** (#32) GuiBase2d `AbsoluteRotation` and GuiObject `GuiState` and `InputSink`, from the estimated layout and synthetic input.
101. [x] **Avatar body parts.** (#32) HumanoidDescription `Head`, `Torso`, `LeftArm`, `RightArm`, `LeftLeg` and `RightLeg` and their colors, applied to the rig by `ApplyDescriptionAsync`.
102. [x] **Ragdolls.** (#32) The `Humanoid.Ragdoll` event and `Animator:ApplyJointVelocities`. This is the ragdolls entry of the Systems table.
103. [x] **Animation priority.** (#32) AnimationTrack `Priority`, from the animation fixture or Core, and Animator `EvaluationThrottled`. Combat code sets a track's priority right after loading it, and reads it as nil today.
104. [x] **Image load state.** (#32) ImageLabel and ImageButton `IsLoaded`, the way Sound's works: images in the place have loaded, and one set during the session loads on the next frame unless a fixture marks it missing. UI code waits on it before showing a frame.
105. [x] **Weld activity.** (#32) WeldConstraint `Active`, true while the weld is enabled and it and both its parts are in Workspace. Workspace `InsertPoint` and Terrain `MaterialColors` leave the baseline: Roblox documents them as Studio editor fields.
106. [x] **Camera state and age checks.** (#32) Player `GetCameraState`, from the player's client camera, and `PromptAgeCheck`, with outcomes a test controls that set `AgeChecked`.
107. [x] **Collections.** (#33) CollectionService `CreateCollection` and `GetCollections` and the Collection datatype, with its query syntax and callbacks, kept live as instances join and leave. New games build kill bricks and pickups on them.
108. [x] **Chat styles and groups.** (#33) Players `BubbleChat` and `ClassicChat` from the place's chat style, and TextChatService `ChatTranslationEnabled` and `GetChatGroupsAsync`, from fixtures.
109. [x] **Data store scopes and rate limits.** (#33) DataStoreOptions `AllScopes`, with keys prefixed by their scope, and DataStoreService `SetRateLimitForRequestType` setting the request budgets.
110. [x] **UI styles.** (#33) StyleSheet, StyleRule and StyleLink applied to GUI objects, and Instance `GetStyled`, `GetStyledPropertyChangedSignal` and `StyledPropertiesChanged`.
111. [x] **Solid modeling.** (#33) BasePart `UnionAsync`, `SubtractAsync` and `IntersectAsync`, returning a UnionOperation with the combined bounds. This is the CSG entry of the Systems table.
112. [x] **Collision summaries.** (#33) BasePart `BindToCollisionSummaries`, reporting the touches the spatial index finds each step.
113. [x] **Web streams.** (#33) HttpService `CreateWebStreamClient`, from the HTTP fixture.
114. [x] **Virtual input and VR recentering.** (#33) UserInputService `CreateVirtualInput` and `RecenterUserHeadCFrame`.
115. [x] **Free assets and mesh parts.** (#33) InsertService `GetFreeModelsAsync`, `GetFreeDecalsAsync` and `CreateMeshPartAsync`, AssetService `CreateMeshPartAsync`, `LoadAssetAsync` and `SearchAudioAsync`, and MeshPart `ApplyMesh`, from fixtures.
116. [x] **Editable images and meshes.** (#34) AssetService `CreateEditableImage`, `CreateEditableImageAsync`, `CreateEditableMesh`, `CreateEditableMeshAsync` and `ComposeDecalAsync`, the EditableMesh class and EditableImage's projected draws. EditableImage and its creation methods came in #33.
117. [x] **Asset and place creation.** (#34) AssetService `CreateAssetAsync`, `CreateAssetVersionAsync`, `CreatePlaceAsync`, `CreatePlaceInPlayerInventoryAsync`, `SavePlaceAsync`, `CreateDataModelContentAsync`, `CreateDecalAsync`, `CreateSurfaceAppearanceAsync`, `CreatePlatformContentAsync`, `PromptCreatePlatformContentAsync` and `PromptImportAnimationClipFromVideoAsync`, recorded for assertions.
118. [x] **Calls and sharing.** (#34) SocialService call invites (`CanSendCallInviteAsync`, `CallInviteStateChanged` and `OnCallInviteInvoked`), the phone book, link sharing, feedback prompts and self view, from fixtures.
119. [x] **General property replication.** (#34) Server writes to any property, and new, moved and removed instances, reach running clients on the next heartbeat in tests as well as in Play. A client that starts later copies each service's saved properties, and references to instances outside a copied tree point at the client's own copies, or stay nil until those arrive. Tests could only see names, attributes and a few part properties before. This is the general property replication entry of the Systems table.
120. [x] **Pathfinding costs, modifiers and links.** (#34) AgentParameters `Costs` by material and PathfindingModifier label, PassThrough modifiers, and PathfindingLinks with their labels on waypoints. NPC code sets costs when it creates a path.
121. [x] **Climbing.** (#35) Humanoids climb TrussParts and ladders in the Climbing state, firing `Humanoid.Climbing`, and `AgentCanClimb` lets a path climb TrussParts. NPCs in obbies and towers need it.
122. [x] **Remote payload limits and unreliable drops.** (#34) Roblox's size limits on remote payloads, UnreliableRemoteEvent drops under a seeded loss rate, and their errors and warnings. Games fire remotes in their main loop.
123. [x] **Network latency.** (#34) A one-way delay for remote messages, invocations and replication on the virtual clock, set from the command line or a fixture, so client prediction and lag compensation can be tested.
124. [x] **The GetAsync cache.** (#34) DataStore `GetAsync` caches each key for 4 seconds on a server, and `DataStoreGetOptions.UseCache` skips it. Data loads at startup read through it.
125. [x] **R6 rigs.** (#34) Characters spawn as R6 when the game asks for it, with R6 limbs, joints and `Humanoid.RigType`, and `CreateHumanoidModelFromDescription` builds either rig.
126. [x] **Rigid-body dynamics.** (#55) Unanchored assemblies fall, collide and come to rest, and impulses, velocities and explosions push them. Ragdolled limbs fall apart. This is the largest Systems entry and may take several runs.
   Loose assemblies fall, collide, rest and take velocities and impulses on Rapier, and assemblies take Roblox's root part (`AssemblyRootPart`, `GetRootPart`, #36). Rigs have Roblox's joints, dead characters break apart or ragdoll on their ball sockets, and Physics-state characters fall as bodies (#37). Characters and loose bodies push each other by their masses, and characters weigh on the bodies they stand on (#38). Characters push each other (item 154). Explosions push the parts they hit by the impulse and spin Studio applies, measured in a playtest (#55).
127. [x] **Constraints.** (#35) Hinges, springs, ropes, rods, prismatic and ball-socket constraints, and the movers (AlignPosition, AlignOrientation, LinearVelocity, AngularVelocity, VectorForce and Torque), on rigid bodies.
128. [x] **Streaming.** (#35) With StreamingEnabled, instances stream in and out around each player's focus by StreamingTargetRadius and StreamingMinRadius, models follow their ModelStreamingMode, and `RequestStreamAroundAsync` and persistent models change what a client holds.
129. [ ] **Avatar assets.** Accessories, clothing, faces and body scales from asset fixtures, loaded onto characters by HumanoidDescription and avatar rules.
   HumanoidDescriptions load accessories, clothing, faces and body scales from `headless.assets`, avatar collision rules add the single collider and hitbox, and accessory and clothing rules override slots, strip sounds, scripts, VFX and emissives, and limit accessory size. Body rules clamp scales, fit the height and pick the rig (#36), and body part overrides load or restore parts (#37). Animation rules set AllowCustomAnimations by AnimationPacksMode and override the Animate script's clips, 0 restoring the standard R15 IDs of Roblox's default Animate script (#38). StandardR6 writes the R6-style clips Studio writes, and StandardR15 with overrides leaves custom animations on, as Studio does (#55). Remaining: the layered clothing limit, which needs clothing fitted to the body.
130. [x] **Data limits.** (#35) DataStore version expiry and memory store per-structure and per-partition limits.
131. [x] **Terrain saved in the place.** (#48) Voxels read from the place file, so ReadVoxels, raycasts and characters see saved terrain.
   The SmoothGrid decoder follows rbx-dom PR #444 and reads the Studio-saved fixtures in `tests/fixtures/terrain` exactly as Studio does. Item 210 adds Expanded Terrain.
132. [x] **Styled layout and transitions.** (#35) Styled values reach the estimated layout, style transitions animate on the virtual clock and StyleQuery instances are evaluated.
133. [x] **Sound playback regions.** (#35) `PlaybackRegion`, `LoopRegion` and their enabled flags change a sound's time, length and loops.
134. [x] **Thread-safety checks.** (#35) Methods marked unsafe refuse calls in a desynchronized phase, and simulation access checks apply to code bound to simulation steps.
135. [x] **CSG geometry and explosion craters.** Unions and negations keep their geometry for queries and collisions, and explosions carve terrain.
   Explosions carve craters in terrain cells and in Fill primitives wholly inside the blast (#36). PartOperation `SubstituteGeometry` takes another operation's geometry, with the size Studio gives it (#53). Craters cut into Fill primitives that cross the blast's edge came in item 211. Exact geometry, beyond the bounding boxes, is item 241.
136. [x] **No-collision constraints.** (#36) NoCollisionConstraint keeps its two parts from colliding in the dynamics world and in collision summaries. Vehicles and ragdolls create them at startup.
137. [x] **Cylindrical and universal constraints.** (#36) CylindricalConstraint slides and turns with its limits, motors and servos, and UniversalConstraint keeps two axes perpendicular within its cone. Vehicle suspensions and drive shafts use them.
138. [x] **Plane and torsion spring constraints, and line forces.** (#36) PlaneConstraint, TorsionSpringConstraint with its limit cone, and LineForce with its inverse square law and reaction force.
139. [x] **Streaming integrity and bandwidth.** (#48) StreamingIntegrityMode pauses a client's gameplay while the area around its character has not streamed in, with a bandwidth limit that makes streaming take time.
140. [x] **Animation poses.** (#37) Animation fixtures' keyframes set Motor6D `Transform` and move the limbs, so hitboxes and raycasts follow animations.
141. [x] **Body part and animation assets.** (#37) HumanoidDescription body parts and animation IDs load meshes and animations from asset fixtures onto characters.
142. [x] **Path instances.** (#37) `PathfindingService:CreatePath` returns a Path instance, with `Destroy`, `IsA` and the Instance members, instead of a table.
143. [x] **Other servers.** (#37) A fixture of other servers for MessagingService and memory stores, with delivery delays and update conflicts.
144. [x] **Default data store limits.** (#37) Roblox's per-request-type budgets apply by default, as in a live server, with a setting to turn them off for tests that do not need them.
145. [ ] **Concurrent parallel phases.** Actors' desynchronized code runs on worker threads, as Roblox runs it, while results stay deterministic.
146. [x] **Limbs on a living character's loose joints.** (#38) A living character's parts that no rigid joint holds to its root, such as a limb whose AnimationConstraint or Motor6D a script disables, hang from the character on their ball sockets and other constraints as rigid bodies, while the character still walks. Combat games ragdoll limbs this way on hits.
147. [x] **Physical AnimationConstraints.** (#38) An AnimationConstraint with IsKinematic false drives its parts toward its Transform with forces and torques, by LinearStrength, AngularStrength, their damping, MaxForce and MaxTorque, so limbs and animated props push and are pushed.
148. [x] **Per-key data store throughput.** (#38) Each key's reads and writes count against Roblox's 25 MB and 4 MB a minute, rounded up to the kilobyte per request, failing with KeyThrottled past them.
149. [x] **Shorelines.** (#39) Terrain cells hold water alongside a solid, as Roblox's shorelines do, so FillBlock and WriteVoxels water does not replace the solid it shares a cell with.
   Cells hold both, through the voxel channels, ReadVoxels, ReplaceMaterial, craters and region copies. WriteVoxels, which writes one material per cell, sets the whole cell. Fill methods add separate shapes, so FillBlock water lies beside a solid shape rather than in its cells; Roblox documents that fills overwrite the terrain inside them.
150. [x] **Player mouse.** (#38) Mouse `Hit`, `Target`, `TargetFilter`, `TargetSurface`, `Origin`, `UnitRay`, `X`, `Y`, `ViewSizeX`, `ViewSizeY` and `Icon`, from the synthetic mouse and the camera, and its `Button1Down`, `Button1Up`, `Button2Down`, `Button2Up`, `Move`, `WheelForward`, `WheelBackward` and `Idle` events. Tools aim with `mouse.Hit` every frame, and reading it raised an error.
151. [x] **Humanoid root part on clients.** (#38) `Humanoid.RootPart` on a client's copy of a character, and on a humanoid the character controller has not moved yet. Client camera and movement code reads it each frame, and it was nil.
152. [x] **Game time.** (#38) `Workspace.DistributedGameTime`, counting the server's time since it started and a client's since it connected. Round timers and anti-cheat checks read it, and it stayed 0.
153. [x] **Default client camera.** (#39) On a client, CurrentCamera is Custom and its CameraSubject the local character's Humanoid once it spawns, as the engine sets them, and the default camera follows the subject at the default zoom between StarterPlayer's zoom limits, so camera-relative movement and Mouse rays start behind the character. Client code reads the camera every frame; today it stays Fixed at its starting CFrame.
154. [x] **Characters pushing each other.** (#39) Characters collide by their torso, head and root, as Roblox's rigs do, so the character controller stops at another character and pushes it by their masses instead of passing through it. This is the last "characters pushing each other" entry of the Systems table.
155. [x] **A new place's services.** (#39) With `--empty`, the DataModel starts with the services a new Studio place has, such as Lighting, ReplicatedStorage and StarterPlayer, so `game.Lighting` and similar lookups resolve at startup as they do in Roblox.
156. [x] **Client-driven characters.** (#39) On the owning client, `Humanoid:Move`, `MoveTo`, `Jump` and `Player:Move` drive the player's character, as Roblox's clients simulate their own characters; today a LocalScript's movement calls do nothing. Custom control scripts move characters this way every frame.
   A client's own WalkSpeed, JumpPower and other movement property writes came in item 165.
157. [x] **Default character controls.** (#39) In Play, without a game PlayerModule, the default ControlModule walks the local character from W, A, S, D and the arrow keys and the gamepad's left thumbstick, relative to the camera, and jumps with Space and ButtonA, following DevComputerMovementMode and `GetControls():Enable()` and `Disable()`, so key input moves characters as it does in Roblox.
   Keyboard movement, Space and ButtonA jumps. The left thumbstick came in item 166, and touch controls and click-to-move are items 167 and 169.
158. [x] **Camera input.** (#40) The default camera turns with the right mouse button held, the Left and Right arrow keys and the gamepad's right thumbstick, and zooms with the mouse wheel and the I and O keys, between the zoom limits.
159. [x] **Camera occlusion.** (#40) DevCameraOcclusionMode Zoom moves the default camera in front of parts between it and the subject, as Roblox's Poppercam does, and Invisicam fades them.
160. [x] **Mouse lock.** (#40) With DevEnableMouseLock, Shift toggles mouse lock: the mouse centers, the camera shifts over the shoulder and the character faces the camera's heading.
161. [x] **Other camera types.** (#40) The default camera's Follow, Track, Orbital, Attach and Watch types and the Follow and Orbital movement modes.
162. [x] **Starter character settings.** (#40) A spawned character's Humanoid takes StarterPlayer's CharacterWalkSpeed, CharacterJumpPower, CharacterJumpHeight, CharacterUseJumpPower and CharacterMaxSlopeAngle, and the player's AutoJumpEnabled, as Roblox documents. Places set these in Studio, and today every character walks at 16 whatever the place says.
163. [x] **Jump height.** (#40) With UseJumpPower false, a Humanoid jumps to JumpHeight under the Workspace's Gravity; today it always jumps with JumpPower.
164. [x] **Slope limits.** (#41) A Humanoid on a slope steeper than its MaxSlopeAngle slides down it instead of walking up, as Roblox documents. Obbies and maps limit climbing this way.
   Characters now stand still on walkable slopes, where they slid down before, and walk up slopes to about 78 degrees at the default 89.
165. [x] **A client's own movement properties.** (#40) A LocalScript's writes to its own character's WalkSpeed, JumpPower, JumpHeight, UseJumpPower and AutoRotate drive its movement, as Roblox's clients simulate their own characters; today the controller reads the server's values. Sprint scripts set WalkSpeed this way.
166. [x] **Thumbstick movement.** (#40) The default controls walk the local character from the gamepad's left thumbstick (`headless.thumbstick`), relative to the camera, as Roblox's gamepad controls do.
167. [x] **Touch controls.** (#41) On touch clients, the default controls' dynamic thumbstick and jump button walk and jump the local character from touches.
168. [x] **Camera touch input.** (#40) On touch clients, a one-finger drag turns the default camera and a pinch zooms it, as Roblox's camera input does.
169. [x] **Click-to-move.** (#41) With the ClickToMove movement mode, clicking the ground walks the local character there along a path. Roblox's controller takes a right-click or a touch tap.
170. [x] **Vehicle camera.** (#41) A VehicleSeat subject gets Roblox's vehicle camera, which follows the vehicle's heading and speed.
171. [x] **Camera toggle mode.** (#41) The CameraToggle movement mode toggles between locked and free rotation with the right mouse button, as Roblox documents, raising the camera while locked.
172. [x] **Seats.** (#41) A character that touches an enabled Seat or VehicleSeat sits on it, welded to it by a SeatWeld, with Occupant, SeatPart, Sit and the Seated state and event, as Roblox documents, and rides along as the seat moves. A jump gets it up, with Roblox's 3-second cooldown before it sits on that seat again. `Seat:Sit` seats it the same way. Games with chairs and vehicles rely on this at startup.
173. [x] **Vehicle seat controls.** (#41) The occupant's default controls set a VehicleSeat's ThrottleFloat and SteerFloat every frame, and Throttle and Steer with them, as Roblox's VehicleController does, and server scripts read them. Car scripts read them in their main loop.
174. [x] **Touch devices' preferred input.** (#41) PreferredInput is Touch on a client with TouchEnabled and no keyboard, mouse or gamepad, as Roblox documents, so the touch controls and touch camera modes start without a test setting it.
175. [x] **Classic thumbstick.** (#41) The Thumbstick touch movement mode's fixed thumbstick walks the local character, as Roblox's ClassicThumbstick does.
176. [x] **Default character scripts.** (#42) In Play, a character gets Roblox's default Animate LocalScript, with its animation values, weights and PlayEmote hook, and its Health Script, unless StarterCharacterScripts holds a script of that name, as Roblox documents. Animate plays the idle, walk, run, jump, fall, climb, sit and swim animations by the Humanoid's state, and Health regenerates 1% of MaxHealth a second. Games call `character:WaitForChild("Animate")` at spawn to swap animations, which waits forever today.
   Animate's tracks play on the client's Animator without reaching the server's. Animate plays jump from the Jumping event since item 186 (#43).
177. [x] **Spawn locations.** (#42) Characters spawn on a random enabled SpawnLocation open to their team (Neutral, or a matching TeamColor), or at `Player.RespawnLocation`, and AllowTeamChangeOnTouch moves a player who touches a spawn to its team. Team games and obbies place players this way at startup; today every character spawns on the first SpawnLocation found.
178. [x] **Spawn force fields.** (#42) A character spawning at a SpawnLocation gets a ForceField for the spawn's Duration, and `Humanoid:TakeDamage` leaves humanoids a ForceField protects unharmed, as Roblox documents.
179. [x] **Network ping.** (#42) `Player:GetNetworkPing` returns the round trip of the simulated network latency; today it is always 0. Lag compensation reads it every shot.
180. [x] **Tool pickups.** (#43) A character that touches the Handle of a Tool in the Workspace picks it up and equips it, as Roblox's tools guide documents.
181. [x] **Backpack hotbar.** (#43) With the Backpack CoreGui enabled, the number keys equip and unequip a player's tools in hotbar order, and Backspace drops an equipped tool whose CanBeDropped is true, as Roblox's default backpack does.
182. [x] **Swimming.** (#43) A Humanoid in terrain water enters the Swimming state, swims at 87.5% of its WalkSpeed and fires `Humanoid.Swimming`, as Roblox documents.
183. [x] **Idle players.** (#43) `Player.Idled` fires on a client about two minutes after its last input and every 30 seconds after, and players idle for 20 minutes are disconnected, as Roblox documents. AFK systems listen for it.
184. [x] **Tool grips.** (#43) Equipping a tool with a Handle welds it to the character's right hand with a RightGrip Weld, C0 the hand's RightGripAttachment and C1 the tool's Grip, which it follows, and unequipping removes it, as Roblox does, so a held tool moves with the hand. Sword hitboxes ride the hand; today an equipped tool keeps its handle where it was, and an unanchored one falls out of the character.
185. [x] **Humanoid events on the owning client.** (#43) StateChanged, Running, Jumping, FreeFalling and the other state events fire on a client's copy of its own character's Humanoid, and `AssemblyLinearVelocity` reads the character's velocity there. Client animation and movement scripts listen for them, and today they never fire (found in #42).
186. [x] **Jumping and Landed states.** (#43) A jump enters the Jumping state before Freefall, and reaching the ground after Freefall passes through Landed, as the HumanoidStateType reference documents. Double-jump and landing scripts wait for them on StateChanged; today a jump goes straight to Freefall and a landing to Running.
187. [x] **References to respawned characters.** (#43) In `--empty` runs, a reference the server writes to a respawned character's parts, such as `Seat.Occupant`, reaches the client as its copy of the new character rather than an orphaned copy (found in #41).
188. [x] **Track more classes.** (#45) Extend the parity tracker to 82 more classes that game scripts use, such as ScriptContext, LogService, the UI layouts, the Input Action System, the audio API, joints and constraints, character controllers and more platform services, then add their gaps to this roadmap. A missing member on an untracked class stopped scripts without showing in the coverage.
189. [x] **Script errors and logs.** (#45) `ScriptContext.Error` for errors that end a script's thread, and LogService's `MessageOut`, `GetLogHistory`, `ClearOutput`, structured `Output`, `Info`, `Warn`, `Error` and `Log`, and `GetLogger` with its Logger objects. Error reporters and analytics connect them at startup.
190. [x] **Layout content sizes.** (#45) UIGridStyleLayout `AbsoluteContentSize` and `ApplyLayout`, UIGridLayout `AbsoluteCellSize` and `AbsoluteCellCount`, and ScrollingFrame `AbsoluteCanvasSize` and `AbsoluteWindowSize`, from the estimated layout, which now places list and grid members and scrolling canvases. Shop and inventory UIs size their canvases from AbsoluteContentSize at startup, and reading it raised an error.
   AutomaticSize, padding, the UI constraints, UIScale and flex came in item 207, and table layouts in item 209.
191. [x] **Input actions.** (#45) InputContext, InputAction and InputBinding: bound keys, mouse buttons, gamepad input and touch buttons drive each action's state, `Pressed`, `Released` and `StateChanged` by context priority and sinking, with `GetState` and `InputBinding:Fire`. This is Roblox's recommended input API.
   Analog thresholds, ResponseCurve, touch positions and the default controls' use of actions are not modelled.
192. [x] **Audio players.** (#45) AudioPlayer `Play`, `Stop`, `IsPlaying`, `IsReady`, `TimeLength`, `TimePosition`, looping and the `Ended` and `Looped` events on the virtual clock, from the sound length fixture. Games on the new audio API start music and effects this way.
193. [x] **Audio wiring.** (#45) Wire `Connected`, and `GetConnectedWires`, `GetInputPins`, `GetOutputPins` and `WiringChanged` on the audio classes, AudioEmitter and AudioListener attenuation curves, audibility and interacting emitters and listeners by distance, and AudioDeviceInput access lists.
194. [x] **Motors and joint properties.** (#45) `Motor:SetDesiredAngle` with `CurrentAngle` turning toward DesiredAngle at MaxVelocity, `JointInstance.Active`, Motor6D `ChildName` and `ParentName`, Accoutrement `AttachmentPos`, `AttachmentForward`, `AttachmentRight` and `AttachmentUp`, AlignOrientation `LookAtPosition`, `PrimaryAxis` and `SecondaryAxis`, `VehicleSeat.AreHingesDetected` and `ControllerBase.Active`. Reading any of them raised an error.
195. [x] **Live configs.** (#45) ConfigService `GetConfigAsync`, `GetConfigForPlayerAsync`, `SetTestingValue` and `ClearTestingValue`, and ConfigSnapshot, from a fixture of config values, so feature flags and experiments can be tested.
196. [x] **User info lookups.** (#45) UserService `GetUserInfosByUserIdsAsync` and `GetUserFromGlobalUserIdAsync`, from the users fixture. Leaderboards fetch display names this way.
197. [x] **Asset fetch status.** (#45) ContentProvider `GetAssetFetchStatus`, `GetAssetFetchStatusChangedSignal`, `AssetFetchFailed` and `BaseUrl`, following PreloadAsync and the asset fixtures, and the encrypted asset key registry.
198. [x] **Memory and performance stats.** (#48) Stats `GetTotalMemoryUsageMb`, `GetMemoryUsageMbForTag` and its properties, such as `HeartbeatTime`, `InstanceCount` and `PrimitivesCount`, from the simulation. Debug overlays read them every second, and each raised an error.
199. [x] **Haptics.** (#48) HapticService `IsVibrationSupported`, `IsMotorSupported`, `SetMotor` and `GetMotor` for gamepads, with the motor values recorded for tests.
200. [x] **Page layouts.** (#48) UIPageLayout `JumpTo`, `JumpToIndex`, `Next` and `Previous`, `CurrentPage`, and the `PageEnter`, `PageLeave` and `Stopped` events, with its tween on the virtual clock.
201. [x] **Notification opt-in.** (#48) ExperienceNotificationService `CanPromptOptInAsync`, `PromptOptIn` and `OptInPromptClosed`, with outcomes from a fixture.
202. [x] **Voice chat lookups.** (#48) VoiceChatService `IsVoiceEnabledForUserIdAsync` and `GetChatGroupsAsync`, from a fixture.
203. [x] **Rewarded ads.** (#48) AdService `GetAdAvailabilityNowAsync`, `ShowRewardedVideoAdAsync`, `CreateAdRewardFromDevProductId` and the ad opportunity and disclosure methods, with outcomes from a fixture.
204. [x] **Avatar editor.** (#49) AvatarEditorService prompts (save avatar, outfits, favorites, inventory access) with outcomes from a fixture, and its catalog, inventory, outfit and avatar rules queries from fixtures.
205. [x] **Effect details.** ParticleEmitter `Clear` and `LocalTransparencyModifier`, and BillboardGui `CurrentDistance` and `DistanceStep`. The scroll velocity this item also held is item 320's.
   Emitters keep live particles that `Clear` removes, with `LocalTransparencyModifier`, and billboards measure `CurrentDistance` by `DistanceStep` with its change signals (#49). The mouse wheel scrolls ScrollingFrames as it does in Studio, which leaves no inertia (#55). Remaining: ScrollingFrame scroll velocity, which needs touch-drag scrolling with inertia; Studio's mouse cannot drag-scroll, so its constants need a touch device or the Device Emulator.
206. [x] **Character controllers.** (#49) A ControllerManager moves its RootPart with its active GroundController, AirController, ClimbController or SwimController, and ControllerPartSensors report what they sense, as Roblox's character controller library does.
   ControllerPartSensors sense floors and ladders and BuoyancySensors sense water, on read or by hand, with OnSensorOutputChanged, and Humanoids with EvaluateStateMachine false leave their characters to their ControllerManagers. The CCL ability library itself (`@rbx/AvatarAbilities`) is a Roblox package, not engine behavior.
207. [x] **UI sizing rules.** (#49) GuiObject `AutomaticSize`, UIPadding, UISizeConstraint, UIAspectRatioConstraint, UITextSizeConstraint, UIScale and UIFlexItem with the list layout's flex modes apply in the estimated layout, so AbsoluteSize, AbsolutePosition and the layouts' content sizes follow them (found in item 190).
208. [x] **Streaming under memory pressure.** (#49) A fixture marks a client low on memory, and with StreamOutBehavior LowMemory, the default, the client streams out regions beyond StreamingMinRadius, furthest from its foci first, as Roblox documents. Today nothing streams out without Opportunistic, so tests cannot check that a game copes with parts leaving.
209. [x] **Table layouts.** (#49) UITableLayout places its sibling rows, or columns by MajorAxis, and their cells in the estimated layout, with Padding, FillEmptySpaceColumns, FillEmptySpaceRows and the cells' size constraints. Roblox's reference and its layout guide describe the base cell size differently, so the model needs care.
210. [x] **Expanded Terrain.** (#118) Places saved with Expanded Terrain load their voxels, from the `VoxelGridAssetContentMap` chunk entries, as Studio reads them. Roblox does not document the format: it was worked out from the Studio-saved fixtures in `tests/fixtures/terrain`, whose every cell reads back as in Studio. A place whose entries lie in an uploaded asset loads without terrain, with a warning.
211. [x] **Fill primitives in terrain edits.** (#50) ReplaceMaterial changes the part of a Fill primitive inside its region, and explosion craters cut into primitives that cross the blast's edge, as they do cells. The crater half is also in item 135.
   A primitive an edit crosses becomes cells first. Air fills, which removed every primitive they touched in full and left cells alone, now empty the terrain inside them (found in this item).
212. [x] **Track more classes.** (#50) Extend the parity tracker to 143 more classes that game scripts use, such as EncodingService, ViewportFrame, BodyColors, DragDetector, the keyframe and Bone classes, the audio effects, VideoFrame, Path2D, the chat configurations and more platform services, then add their gaps to this roadmap. Coverage fell from 1065 of 1067 to 1146 of 1321.
213. [x] **Property values on new classes.** (#50) ViewportFrame `CurrentCamera`, BodyColors' BrickColor properties, ExperienceInviteOptions, BubbleChatMessageProperties, TrussPart `Style`, DataModel `Genre`, Decal `ColorMap` and `ColorMapContent`, Sparkles `Color`, `LocalTransparencyModifier` on Beam, Trail and Fire, WrapLayer and WrapTarget `Color`, `DebugMode` and `ReferenceOriginWorld`, and the FaceControls poses. Reading or writing any of them raises an error; shop previews set `CurrentCamera` at startup.
   Defaults, ranges and rounding follow a fresh instance in Studio, and BodyColors, Decal and Sparkles mirror their other properties, as there. WrapLayer and WrapTarget `Color` and `DebugMode` moved to item 239: Studio reports them as not valid members, so their values cannot be checked.
214. [x] **EncodingService.** (#50) `Base64Encode`, `Base64Decode`, `CompressBuffer`, `DecompressBuffer`, `GetDecompressedBufferSize`, `ComputeStringHash` and `ComputeBufferHash`, as Roblox documents them. Save and network code compresses and hashes data at startup and when saving.
215. [x] **Animation controllers and bones.** (#51) AnimationController `GetPlayingAnimationTracks` and `AnimationPlayed` through its Animator, and Bone `Transform`, `TransformedCFrame` and `TransformedWorldCFrame`, posed by animations as Motor6Ds are. NPCs without a Humanoid animate this way.
216. [x] **Drag detectors.** (#51) DragDetector `DragStart`, `DragContinue` and `DragEnd` from mouse and touch input on clients, its drag styles and response styles, `AddConstraintFunction`, `SetDragStyleFunction`, `SetPermissionPolicyFunction`, `GetReferenceFrame`, `RestartDrag` and the axis properties. Building and physics games drag parts in their main loop.
   Gamepad and VR drags, TrackballRollFactor, ApplyAtCenterOfMass and cursor icons are not modelled. ClickDetector events came in item 240 (found in this item).
217. [x] **UI drag detectors.** (#51) UIDragDetector `DragStart`, `DragContinue` and `DragEnd`, its drag styles, `AddConstraintFunction`, `SetDragStyleFunction`, `GetReferencePosition` and `GetReferenceRotation`, moving GUI objects in the estimated layout.
   Gamepad selection drags, UIDragSpeedAxisMapping and cursor icons are not modelled, and BoundingUI ignores rotation.
218. [x] **Video playback.** (#51) VideoFrame `Play`, `Pause`, `IsLoaded`, `Resolution`, `TimeLength` and the `Loaded`, `Played`, `Paused`, `Ended` and `DidLoop` events on the virtual clock, from a fixture of video lengths. Lobbies start videos at startup.
219. [x] **Material overrides.** (#51) MaterialService `GetBaseMaterialOverride`, `SetBaseMaterialOverride` and `GetMaterialVariant`.
220. [x] **Keyframe sequences.** (#51) KeyframeSequence, Keyframe and Pose `Add`, `Get` and `Remove` methods, and KeyframeSequenceProvider `GetKeyframeSequenceAsync`, `RegisterKeyframeSequence`, `RegisterActiveKeyframeSequence` and `GetAnimationsAsync`, with sequences from the animation fixtures.
221. [x] **Movement mode settings.** (#51) PlayerScripts `RegisterComputerMovementMode`, `RegisterTouchMovementMode`, the camera movement mode forms and their `Clear` methods, which choose the modes a player's settings menu offers.
222. [x] **Dialogs.** (#51) Dialog `GetCurrentPlayers`, `DialogChoiceSelected` and `InUse`, with a fixture that picks a player's dialog choices.
223. [x] **Chat window layout.** ChatWindowConfiguration `DeriveNewMessageProperties`, and `AbsolutePosition` and `AbsoluteSize` of the chat window, input bar and channel tabs, with the input bar's `IsFocused`.
   `DeriveNewMessageProperties` and the input bar's focus from / and KeyboardKeyCode with `IsFocused` (#51). The places and sizes (#115) follow Studio's in 192 of 192 cases recorded in 12 screen sizes.
224. [x] **Path2D.** (#51) Control point methods, `ControlPointChanged`, and positions, tangents, lengths and bounding rectangles along the curve.
225. [x] **Beam and trail effects.** (#52) Beam `SetTextureOffset` and Trail `Clear`.
226. [x] **Applied accessories.** (#52) AccessoryDescription `GetAppliedInstance` for the accessories a HumanoidDescription put on a character.
227. [x] **Captures.** (#52) CaptureService screenshots, video captures, gallery prompts and uploads, with outcomes from a fixture.
228. [x] **Real-world commerce.** (#52) CommerceService product info, eligibility and purchase prompts, with outcomes from a fixture.
229. [x] **Generation services.** (#52) GenerationService mesh and model generation and TextGenerator `GenerateTextAsync`, with results from a fixture.
   The ephemeral methods, which Roblox documents as only for Roblox Assistant in Studio edit mode, and `SegmentMeshAsync`, which only Studio may call, leave the baseline.
230. [x] **Avatar creation.** (#65) AvatarCreationService generation, previews, prompts and UGC validation, with outcomes from a fixture and the avatar rules.
   The `ValidateUGC` methods, which Roblox documents as Studio only, leave the baseline. `GetValidationRules` returns the rules Studio read on 2026-12-21, and the creation prompts, token details and moderation events answer from a fixture (#53). Sessions, selfies, 2D previews, generated avatars and their loading follow the same fixture (#53). `AutoSetupAvatarAsync` checks its models and takes its result from the same fixture, since Roblox's mesh processing runs in its cloud (#54). `PrepareAvatarForPreviewAsync` moves attachments with their parts' WrapDeformers.
231. [x] **Text to speech and recording.** (#52) AudioTextToSpeech loading and playback and AudioRecorder recording on the virtual clock, from fixtures.
232. [x] **VR navigation.** (#52) VRService touchpad modes, navigation requests, `VREnabled`, `GuiInputUserCFrame` and `ThirdPersonFollowCamEnabled`, from the VR fixture.
233. [x] **IK controls.** (#54) IKControl chains, node CFrames and smoothed targets, solved toward their targets.
234. [x] **Adornment handles.** (#61) Handles, ArcHandles and HandleAdornment mouse events, from the mouse over them.
   HandleAdornment's MouseEnter, MouseLeave, MouseButton1Down and MouseButton1Up fire from the mouse and touches over boxes, spheres, cylinders, cones, images and lines (#54). Handles and ArcHandles, with MouseDrag, and pyramid adornments follow shapes, event order and drags measured in a Studio playtest on 2026-12-22, since Roblox documents none of them.
235. [x] **Audio filters and analysis.** (#57) AudioFilter `GetGainAt`, AudioAnalyzer `GetSpectrum`, `PeakLevel` and `RmsLevel`, AudioSpeechToText `VoiceDetected` and AudioRecorder `TimeLength`.
   AudioRecorder `TimeLength` came in item 231. AudioFilter `GetGainAt` follows Studio's filter designs, and the filter settings clamp as in Studio (#53). AudioAnalyzer `PeakLevel`, `RmsLevel` and `GetSpectrum` measure `headless.waveforms` and `headless.microphones` mixed along the wires, with the buffer, window and scale fitted to Studio's readings of a sound decoded from its install (#56). AudioSpeechToText `VoiceDetected` and `Text` follow `headless.transcripts`, what each source says, heard along the wires on clients in recordings of up to 10 seconds, with Roblox's conversion limit (#57).
236. [x] **Wrap textures.** (#57) WrapTarget `CreateTextureInCageSpaceAsync` and `CreateTextureInTargetSpaceAsync`.
   Textures move between the MeshPart's UV space and the cage's through the nearest point on the other surface, since Roblox does not document its projection.
237. [x] **Device camera.** (#53) PlayerViewService `GetDeviceCameraCFrame`, from a device camera fixture on touch clients.
238. [x] **Fills that overwrite terrain.** (#56) FillBlock, FillBall, FillCylinder and FillWedge of a solid or water overwrite the cells and Fill primitives inside them, as Roblox documents, rather than lying beside them (found in item 211).
   Each cell follows the rule Studio's fills follow, measured in a playtest: a solid or Air fill takes a cell when its share of the cell is at least the cell's occupancy, and water never replaces a solid. Air fills now follow the same rule, which empties a cell rather than leaving a sliver. World-aligned block primitives split exactly around a fill, so only the part near an edit becomes cells, and other shapes become cells whole. ReadVoxels and WriteVoxels with Fill primitives moved to item 242.
239. [ ] **Cage debug properties.** WrapLayer and WrapTarget `Color` and `DebugMode`, which the API reference lists for debug rendering, once Studio exposes them to check their defaults (found in item 213).
240. [x] **Click detectors.** (#53) ClickDetector `MouseClick`, `RightMouseClick`, `MouseHoverEnter` and `MouseHoverLeave`, and the same events on DragDetectors, from mouse and touch input on clients, by MaxActivationDistance and the deepest detector, on both server and client, as Roblox documents. They never fire today, and buttons on parts are common in games (found in item 216).
241. [x] **Exact CSG geometry.** (#60) Unions, subtractions and intersections keep the shape they leave, not only its bounding box, for raycasts, overlap queries and collisions, with CollisionFidelity choosing the collision shape (from the Systems table).
   `GeometryService` `UnionAsync`, `SubtractAsync` and `IntersectAsync`, which the simulator lacked and the tracker did not count, came with it, matching the sizes, masses, centers and order Studio gave. Solids are exact convex pieces that rays, overlaps, characters and bodies meet; a part's `Mass` now follows its shape and density. Unions saved in the place are still boxes (item 245).
242. [x] **Fill primitives as voxels.** (#58) `ReadVoxels`, `ReadVoxelChannels`, the cell helpers, `CountCells` and `CopyRegion` see Fill primitives as the cells Roblox would store, by the fill rule, and `WriteVoxels`, `WriteVoxelChannels`, `FillRegion` and `PasteRegion` overwrite the primitives they reach rather than lying beside them (found in item 238). Generators and minimaps read back the terrain they filled.
   A cell no edit has written reads as what the primitives reaching it leave there, each filling it in turn by the fill rule, and the 17 cell readings Studio gave for item 238 read the same when Fill primitives make the cell. A world-aligned fill now cuts older blocks only at whole cells and turns its edge cells into cells when they hold cells, so a fill that covers half of a full cell leaves it alone, as Studio's does.
243. [x] **R15 hip height.** (#59) R15 rigs start with the hip height Roblox presets for their body, and the character controller holds an R15 character's RootPart at `0.5 * RootPart.Size.Y + HipHeight` above the floor, as Roblox documents, so games that read or set HipHeight get Roblox's behavior. Today an R15 rig's HipHeight reads 0, the controller stands characters by their legs, and the default Animate script's speed scale falls back to 1 (found in this run).
   Studio's `CreateHumanoidModelFromDescription` gives a HipHeight of 2.1924 for a default description, scaling with HeightScale (2.3020 at 1.05, 1.9732 at 0.9), and 2.6414 with ProportionScale and BodyTypeScale 1. Its leg parts are larger than the simulator's block rig (upper leg 1.36, lower leg 1.30 and foot 0.31 studs tall), so the rig's part sizes may need to follow.
   R15 rigs now have the parts and attachments of Studio's default body, BodyTypeScale and ProportionScale reshape them by Roblox's Rthro scaling specification, and HipHeight is preset from the rig attachments, matching Studio's readings for nine sets of scales to 0.0001 stud. `Model:ScaleTo` scales attachments, joint offsets and HipHeight, as Studio's does. The controller could leave a character on a ledge's edge after a step-up, so it slid back at walk speeds under about 16; it now rides the edge over (fixed in this run).
244. [x] **Scaled descendants.** (#60) `Model:ScaleTo` scales every geometric property of a model's descendants, as Roblox documents: constraint lengths, limits, forces and velocities, particle emitter sizes, sound distances and the rest. Today it scales parts, attachments, joint offsets and HipHeight (found in item 243).
   Every class Studio creates was scaled by 2 and 3 there to read which properties change and by what power. Scaling back is exact, models inside multiply their scale, and clones, clients and saved places keep it. Animations scale their joint offsets with the model. Roblox does not document whether the avatar rules' CustomScale changes WalkSpeed and jumping; here it does not.
245. [x] **Saved unions.** (#61) Unions in the place file collide as the shape in their saved physics data, not their box (from the Systems table).
   The format was read from unions of known shape that Studio saved on 2026-12-22 (`tests/fixtures/unions`). Saved MeshParts use it too, and masses and centers are the saved ones. `CollisionFidelity` raised an error on a union or MeshPart that never had it set; it now reads the saved fidelity, or Default (fixed in this item).
246. [x] **Breaking parts apart.** (#60) GeometryService `FragmentAsync` and `GenerateFragmentSites`, voronoi pieces of a part as MeshParts that collide as their shape. Destruction games break walls this way.
247. [x] **Constraints after solid modeling.** (#61) GeometryService `CalculateConstraintsToPreserve`, the attachments, constraints and welds to move onto an operation's results.
   The rows, their keys and the tolerances are those Studio returned for the same parts in a scratch place on 2026-12-22.
248. [x] **Swept parts.** (#61) GeometryService `SweepPartAsync`, a part's shape swept along a path of CFrames.
   Built from Roblox's documentation. Studio crashed on 2026-12-21, and again on 2026-12-22 sweeping a parented part along an ordinary path, so the result's CFrame is not checked against it. Do not call it in Studio to measure it.
249. [ ] **Splitting solids.** GeometryService `SplitApartAsync`. Studio raised "This API is not yet released!" on 2026-12-21, so it waits for Roblox to release it.
250. [ ] **Older saved shapes.** Unions and MeshParts whose saved physics data is of a version before 8 collide as their shape. Places not saved lately hold them, and they are boxes today (found in item 245). Needs samples saved by older Studios, since a current one writes version 8.
   Unions now collide as the operations saved with them when their physics data cannot be read (item 251). Remaining: MeshParts, which save no operations.
251. [x] **Saved unions as operands.** (#65) GeometryService and the older solid modeling methods work on a saved union's exact geometry, from the operations saved in its `ChildData2`, not its collision hulls (found in item 245).
   The data is a model of the operands in the union's own space, with a NegateOperation around each part cut out, nested for unions of unions. Every fixture union leaves its exact volume.
252. [x] **Body movers.** (#62) BodyVelocity, BodyPosition, BodyGyro, BodyForce, BodyThrust and BodyAngularVelocity push the part holding them. They did nothing before, and many games still use them for knockback, flight and vehicles.
   Roblox documents what they do but not their forces, so gains, limits and `ReachedTarget` were fitted to Studio playtests on 2026-12-22.
253. [x] **Movers on characters.** (#62) LinearVelocity, VectorForce, AlignPosition, AlignOrientation, the other constraint movers and the body movers dash, lift, hold and turn living characters, from server scripts or the owning client's LocalScripts. Only impulses and velocity writes moved them before.
   A grounded humanoid resists a push as Studio's does, so a weak mover only shifts it. Characters stay upright: movers turn them about the vertical only.
254. [x] **Rocket propulsion.** (#62) RocketPropulsion `Fire`, `Abort` and `ReachedTarget`, flying and facing its Target.
255. [x] **Animation curves.** (#62) FloatCurve, RotationCurve, Vector3Curve, EulerRotationCurve and MarkerCurve keys, markers and sampling, with Studio's automatic tangents, kept by clones, clients and saved places.
   Every sampled value in the tests was read in Studio. The `ValuesAndTimes` format was read from curves it serialized.
256. [x] **Assembly mass.** (#62) `AssemblyMass` and `AssemblyCenterOfMass` cover the whole assembly for characters and anchored assemblies too, where they gave one part's, so a force of `AssemblyMass * Gravity` holds a character up (found in this run).
257. [x] **Constrained values.** (#62) IntConstrainedValue and DoubleConstrainedValue `Value`, `ConstrainedValue` and `Changed`.
258. [x] **Matchmaking attributes.** (#62) MatchmakingService server attributes, from a fixture or `InitializeServerAttributesForStudio`.
259. [x] **Animation clip provider.** (#63) AnimationClipProvider clips, registration and animation lists, from the fixtures KeyframeSequenceProvider uses, and GamePassService `PlayerHasPass`.
260. [x] **Fast characters on the ground.** (#63) A character moving at about 50 studs a second or more can miss the floor for a frame, entering Freefall and Landed (found in item 253).
261. [x] **Movers on parts a client owns.** (#63) A mover a LocalScript makes on a loose part its player owns, by SetNetworkOwner, moves the part (found in item 253).
262. [x] **Procedural models.** (#63) ProceduralModel `ForceGeneration`, `WaitForGenerationAsync` and `GenerationError`, running the Generator module, and GeneratedFolder `SetPrimaryPart`.
263. [x] **Haptic effects.** (#64) HapticEffect `Play`, `Stop`, `Ended` and custom waveforms, on clients whose fixture supports haptics. The built-in effects' lengths, which need a device to measure, come from a fixture.
264. [x] **Video players.** (#63) VideoPlayer playback and events, VideoDisplay wiring, and VideoService samplers, from `headless.videos`.
265. [x] **Gamepad cursor.** (#63) GamepadService `EnableGamepadCursor`, `DisableGamepadCursor` and `GamepadCursorEnabled`, which Studio leaves off without a gamepad, and InputObject `IsModifierKeyDown`.
266. [x] **Moderation and recommendations.** (#63) ModerationService reviewable content, RecommendationService items and events, and IntegrityService's device trust callback, from fixtures.
267. [x] **Reflection.** (#64) ReflectionService classes, properties, methods and events, from Studio's own data in `src/reflection.txt`, for all 969 classes with their types, categories and capabilities.
268. [x] **Audio channels.** (#63) AudioChannelMixer and AudioChannelSplitter wiring and mixing by Layout, and AudioStreamReader and AudioStreamWriter wiring.
269. [x] **Animation node pins.** (#64) AnimationNodeDefinition input pins, in the form Studio saves (AnimationPlayer is item 281).
270. [x] **Sensors in air and water.** (#64) AtmosphereSensor `AirDensity` and `RelativeWindVelocity`, and FluidForceSensor's forces, fitted to a Studio playtest.
271. [x] **Rig, makeup and wrap helpers.** (#65) HumanoidRigDescription and DigitsRigDescription lookups, MakeupDescription `GetAppliedInstance`, WrapDeformer and WrapTextureTransfer, and the cage properties BaseWrap lists.
   The rig lookups and finger controls landed (#64). Makeup, WrapDeformer, WrapTextureTransfer `PrepareProjectionMeshDataAsync` and the cage properties followed. Roblox does not document how a WrapDeformer spreads the gap between cage vertices, and it was not measured, since Studio only deforms meshes inside a place.
272. [x] **Drawn adornments and ads.** (#64) WireframeHandleAdornment lines and text, ParticleEmitter2D `Emit` and `Clear`, and AdGui and AdPortal status (InputActionLabel is item 282).
273. [x] **Rare services.** (#64) NetworkClient events and NetworkServer `EncryptStringForPlayerId`. RemoteCommandService, which Roblox documents as Studio only, leaves the baseline (MLService is item 283).
274. [ ] **Retired classes.** HopperBin, FlagStand, SkateboardPlatform, SkateboardController, CustomEvent and CustomEventReceiver.
   CustomEvent, CustomEventReceiver and FlagStand landed (#64). Remaining: skateboards, which a character stands on in PlatformStanding, joined by a PlatformMotor6D, and whose motion needs measuring, and HopperBin's events, which nothing fired in Studio.
275. [ ] **Value curves.** ValueCurve and CompositeValueCurve. Studio's did nothing on 2026-12-22, returning empty results for every call, so they wait for Roblox to turn them on.
276. [ ] **Animated images and clip evaluators.** AnimationClipProvider's AnimatedImage clips and `GetClipEvaluatorAsync`. Studio raised "AnimatedImage is not enabled" and "GetClipEvaluatorAsync is not currently enabled" on 2026-12-22, so they wait for Roblox to turn them on (found in item 259).
277. [ ] **Video preloading.** VideoPlayer `LoadAsync`. Studio raised "loadAsync is not enabled" on 2026-12-22, so it waits for Roblox to turn it on (found in item 264).
278. [x] **Enum item order.** (#64) `Enum:GetEnumItems` lists items in the same order on every run, by value as Studio does, and `GetEnums` lists enums by name (found in item 265).
279. [ ] **Audio stream buffers.** AudioStreamReader `Read` and `Peek` and AudioStreamWriter `Write` and `Space`. Studio raised "AudioStreamReader is not enabled" on 2026-12-22, so they wait for Roblox to turn them on (found in item 268).
280. [x] **Value serialization.** (#63) SerializationService `SerializeValue` and `DeserializeValue`, in the bytes Studio writes (split from item 267).
281. [ ] **Animation players.** AnimationPlayer playback and parameters. Studio raised "AnimationPlayer:GetParameter is not available yet!" on 2026-12-22 and the AnimatedImage content they play is not enabled, so they wait for Roblox to turn them on (split from item 269).
282. [x] **Input action labels.** (#72) InputActionLabel's `ResolvedText` and `ResolvedImageContent` are empty, as in a Studio playtest on 2026-12-22, where a label on screen resolved nothing for keys, modifiers, names or images.
283. [ ] **Machine learning sessions.** MLService `CreateSessionAsync` and MLSession. Studio raised "MLService is not enabled" on 2026-12-22, so they wait for Roblox to turn them on (split from item 273).
284. [x] **Fluid forces on bodies.** (#65) With `Workspace.FluidForces` Experimental, moving assemblies feel the drag FluidForceSensor measures, and the wind (found in item 270).
285. [x] **Ad and mesh part settings.** (#65) AdGui `AdShape`, `EnableVideoAds`, `FallbackImage` and `FallbackImageContent`, and CollisionPrecision, which Studio reads as 0 whatever is written. Reading any of them raised an error.
286. [x] **Projection settings checks.** (#65) EditableImage `DrawImageProjected` and `SampleImageProjected` refuse a brush without the settings Roblox requires. On 2026-12-22 Studio raised "Param BrushConfig, is missing FadeAngle" and the like, where the simulator used defaults.
287. [x] **Destroyed instances.** (#66) After `Destroy`, an instance keeps its name, properties, attributes, tags and `Clone`, and only its Parent is locked. Reading most of them raised "Instance has been destroyed", which broke cleanup code.
288. [x] **Caught errors.** (#66) `pcall`, `xpcall` and `coroutine.resume` give strings in Studio's words for engine errors. They gave error objects with the instance library's wording and traceback, so `string.find(err, ...)` raised.
289. [x] **Property writes.** (#66) Values convert to a property's type (`"0.5"`, `Material = "Wood"`, any value as a boolean), numbers stay within the ranges measured in Studio, and the rest are refused with Studio's messages.
290. [x] **Creatable classes.** (#66) `Instance.new` refuses classes scripts cannot create, such as BasePart, Players and PlayerGui. It made 313 of them. `headless.create` makes any class for a test.
291. [x] **Circular parents.** (#66) Parenting an instance to itself or to something under it raises. It hung the test.
292. [x] **Deprecated spellings.** (#66) `part.className`, `part:clone()`, `part.brickColor`, `vector.x`, `cframe.p`, `cframe.lookVector` and the like reach the current members, and `Remove` works.
293. [x] **Types of signals.** (#66) `typeof` answers RBXScriptSignal, RBXScriptConnection and Random, and `type` answers userdata or, for a Vector3, vector. They were tables.
294. [x] **Datatype rules.** (#66) `tostring`, constructor arguments, unknown and read-only members, and TweenService:Create's checks follow Studio. An unknown member gave nil.
295. [x] **JSON forms.** (#66) HttpService encodes `{}` as `[]`, other values as null, and NaN, infinities and buffers in Roblox's tagged form, and decodes them back. `GenerateGUID()` has its braces.
296. [x] **loadstring and task arguments.** (#66) Loaded code sees the script's globals, a chunk that does not compile gives nil and the error, and `task` functions check their arguments.
297. [x] **Method arguments.** (#67) Every method checks and converts its arguments as Studio does, from the engine's own parameter list: `"2"` and `true` are numbers, `"Linear"` is an EasingStyle, whole numbers round, and the rest are refused with Studio's messages. Only a dozen methods did, and others failed inside the simulator with its own message (found in item 288).
298. [x] **Instance attributes.** (#69) `SetAttribute` takes an instance in Studio, which reads it back as an InstanceHandle (found in item 288). Roblox does not document it yet, so it follows Studio's answers.
299. [x] **GUI tweens.** (#67) GuiObject `TweenPosition`, `TweenSize` and `TweenSizeAndPosition`, with overriding and callbacks as measured in Studio. The reference calls them deprecated, so the tracker never listed them, and they raised in many shipped games' UI code. Items 300 to 306 were found the same way.
300. [x] **Older character methods.** (#67) Humanoid and AnimationController `LoadAnimation`, Humanoid `PlayEmote`, `ApplyDescription` and `ApplyDescriptionReset`, the Players methods named without Async, and the Humanoid status methods, which add nothing in Studio.
301. [x] **WorldModel queries.** (#67) `Raycast` and every other spatial query, and `BulkMoveTo`, on a WorldModel, which only the Workspace had. Parts in a WorldModel are no longer found, or simulated, in the Workspace.
302. [x] **Older ray and region queries.** (#67) WorldRoot `FindPartOnRay`, `FindPartsInRegion3` and `IsRegion3Empty` with their list forms.
303. [x] **Surface joints of a part or model.** (#67) BasePart and Model `MakeJoints` and BasePart `BreakJoints`, for every pair of surfaces measured in Studio.
304. [x] **Older service methods.** (#67) Names without Async on BadgeService, MarketplaceService, AssetService, InsertService and LocalizationService, `CheckUserBadgesAsync`, ContentProvider `Preload`, `BindActionToInputTypes`, InputAction `Fire`, CollectionService `GetCollection`, PathfindingService's raw and smooth paths, and LocalizationTable's methods by key, such as `SetEntry` and `GetString`.
305. [x] **Older teleports.** (#67) TeleportService `TeleportToPlaceInstance`, `TeleportToPrivateServer`, `TeleportToSpawnByName`, `TeleportPartyAsync` and `ReserveServer`.
306. [x] **Older properties and events.** (#67) `Transparency` on GUI objects, `TextWrap`, `FontSize`, Sound `Pitch`, `MaxDistance` and `MinDistance`, `Players.NumPlayers`, Attachment `Rotation` and the axis methods, `StoppedTouching`, lower-case event names such as `childAdded`, and LayerCollector `GetGuiObjectsAtPosition`.
307. [x] **Tracking deprecated members.** (#67) The coverage counts the members the reference marks deprecated in a figure of their own, and lists the missing ones, so gaps in what older games call no longer go unseen.
308. [ ] **Remaining deprecated members.** The "Missing deprecated members" list below.
   Items 312 to 319 cover most of it. EditableMesh `GetFacesWithAttribute` and `GetVerticesWithAttribute`, and the Constraint debug forces, which Studio refuses to report, followed (#69). Remaining: DataModel `SavePlace`, BasePart `LocalSimulationTouched`, AssetService `GetCreatorAssetID`, AdGui `OnAdEvent` and LayerCollector `GetLayoutNodeTree`, which Studio refuses scripts.
309. [x] **Members the reference leaves out.** ReflectionService lists members that game scripts can use and the API reference does not describe, so nothing tracks them: MemoryStoreService `GetDistributedCounter`, ControlState's fields, AuthService's account links, GenerationService's model generation jobs, AvatarCreationService's validation methods, NotificationService's scheduled notifications, and MarketplaceService `GetPassOwnershipAsync`. Studio can say which of them are turned on.
   On 2026-12-22 Studio raised "ControlState is not enabled", "MemoryStoreDistributedCounter is not enabled." and "Notification Service Not Available", so those wait for Roblox. `GetPassOwnershipAsync` checks its arguments and AvatarCreationService `ValidateUGCAccessoryAsync` answers (item 331).
310. [x] **Backpack on spawn.** (#68) Each spawn replaces the Backpack with a new one filled from StarterPack and the player's StarterGear. It was filled once, as the player joined, so a tool in hand was lost on respawn (found in item 313).
311. [x] **GUI on spawn.** (#68) Each spawn empties the PlayerGui and copies StarterGui again, restarting its scripts, except LayerCollectors whose ResetOnSpawn is false. It was copied once, as the player joined (found in item 310).
312. [x] **Collision group IDs.** (#68) PhysicsService `CreateCollisionGroup`, `SetPartCollisionGroup`, `GetCollisionGroupId` and the rest, and `BasePart.CollisionGroupId`, which decides what a part collides with (split from item 308, as are items 313 to 319).
313. [x] **Older player data and appearance.** (#68) Player `SaveNumber`, `LoadNumber` and the like, `GetFriendsOnline`, `GetRoleInGroup`, `IsBestFriendsWith`, `LoadCharacterAppearance` and `CharacterAppearance`, and Players `GetCharacterAppearanceAsync`.
314. [x] **Data store updates.** (#68) GlobalDataStore `OnUpdate` and DataStore `RemoveVersionAsync`.
315. [x] **Older terrain cells.** (#68) Terrain `GetCell`, `SetCell`, `SetCells`, `GetWaterCell`, `SetWaterCell`, `AutowedgeCell`, `AutowedgeCells` and `IsSmooth`.
316. [x] **Draggable GUI objects.** (#68) GuiObject `Draggable`, `DragBegin` and `DragStopped`.
317. [x] **Older camera methods.** (#68) Camera `PanUnits`, `TiltUnits`, `GetLargestCutoffDistance`, `GetPanSpeed`, `GetTiltSpeed` and `SetCameraPanMode`.
318. [x] **Older analytics events.** (#68) AnalyticsService `FireEvent`, `FireCustomEvent`, `FireInGameEconomyEvent`, `FireLogEvent` and `FirePlayerProgressionEvent`.
319. [x] **Older service members and properties.** (#68) DataModel `ItemChanged`, `OnClose` and private server names, `TextColor`, `Shiny`, `ShadowColor`, Team `Score`, and the older members of BadgeService, InsertService, Teams, GuiService, UserInputService and others.
320. [x] **Touch scrolling.** (#121) A finger scrolls a ScrollingFrame and it coasts when lifted, runs past the ends as ElasticBehavior allows and springs back, with `GetScrollVelocity` and `ResetScrollVelocity`, by speeds measured in Studio's device simulator.
321. [x] **Splitting solids.** The same as item 249, which waits for Roblox.
322. [x] **Exact numbers.** (#69) Vectors and CFrames in properties and attributes keep the 32-bit numbers written. They were rounded to 1/65536, so a Position of 0.1 read back as 0.100006, and sizes, masses, Orientation and Rotation were off the same way. Items 322 to 330 were found by running the same code in Studio and here.
323. [x] **WaitForChild timeouts.** (#69) A timeout that is not above zero raises, even for a child that exists, and one that is no number is ignored.
324. [x] **Connecting no function.** (#69) `Connect` and `Once` log an error and give a dead connection. They raised, which ended scripts that go on in Roblox.
325. [x] **Random unit vectors.** (#69) `Random:NextUnitVector` gives Studio's vector for a seed, and takes one draw.
326. [x] **Axis and angle.** (#69) `CFrame:ToAxisAngle` gives an angle of at most a half turn, about the axis Studio gives. It gave up to a full turn about the opposite one.
327. [x] **Operator errors.** (#69) Datatype operators refuse operands in Studio's words, with the script and line. A number divided by a Vector2, and floor division of a number by a vector, work.
328. [x] **Closest BrickColors.** (#69) Colors match the BrickColor Studio picks. Fractions of a color step were dropped.
329. [x] **Empty tags.** (#72) Nothing to do: a game script's `AddTag("")` adds nothing in Studio either. The empty tag was seen from Studio's command bar.
330. [x] **Vector3 method errors.** (#87) `Vector3.one:Dot(1)` names the script and line, as in Studio.
331. [ ] **Avatar item validation.** AvatarCreationService `ValidateUGCAccessoryAsync`, `ValidateUGCBodyPartAsync` and `ValidateUGCFullBodyAsync`. The first answered in Studio on 2026-12-22, with a list of what is wrong with an accessory (split from item 309).
332. [x] **Luau library gaps.** (#71) `utf8.graphemes`, `utf8.nfcnormalize` and `utf8.nfdnormalize`, the `debug` profiling and memory category functions, `coroutine.finally` and the `buffer` vector reads and writes. Clients also get the same globals as the server; they had the plain versions of 24, such as `typeof` and `CFrame`.
333. [x] **Older mouse and gear members.** (#71) Mouse `KeyDown`, `KeyUp` and `IconContent`, StarterGear `Loaded`, and Controller `BindButton`, `GetButton`, `UnbindButton` and `ButtonChanged`.
334. [x] **Undocumented members of common classes.** (#71) Player `EmotesLoaded`, AnimationTrack targets, DataModel `ClientMemoryPressureChanged` and `ServerLifecycleChanged`, AudioEmitter and AudioListener `GetWorldCFrame`, and members Studio has but has not turned on, which answer or refuse as it does. Classes such as EditableImage and Capture are an "Object" to `typeof` and are not Instances. The rest is item 341.
335. [x] **TestService.** (#71) Its checks, messages, counts and test registry, with TestSuite, TestCase, TestResult and the rest, matched to a run of the same script in Studio.
336. [x] **Queues and counters.** (#71) QueueService and MemoryStoreService `GetDistributedCounter` refuse with Studio's errors, since Roblox has not turned them on.
337. [x] **Core GUI configuration.** (#71) CoreGuiConfiguration's captures, player list and self view objects, and ScreenshotHud.
338. [x] **Terrain voxel operations.** (#71) Terrain `ReadVoxelsAsync_beta` and its write, modify, iterate and clear forms refuse with Studio's error, since Roblox has not turned them on.
339. [x] **Other services.** (#71) NotificationService, FeatureMatchingService, PointsService, JointsService, Selection, OpenCloudService and VoiceChatInternal answer or refuse as Studio does, and SceneAnalysisService counts instances and triangles. The rest is item 342.
340. [x] **Studio setting objects.** (#71) `settings()` raises the error Studio gives game scripts. It returned an object no game script can get. The packaging and patch classes cannot be created, as in Studio.
341. [x] **Remaining members of common classes.** (#72) FluidForceSensor buoyancy, Animator root motion and PhysicsActivitySensor `Active` as Studio reads them, VideoFrame `SubtitlesChanged`, InstanceHandle `Wait`, PackageLink in saved places, and NetworkReplicator `GetPlayer`.
342. [ ] **Remaining service members.** The rest of SceneAnalysisService and MicroProfilerService, StudioTestService `EndTest`, AuthService `PromptAccountLinkAsync`, AssetService `CreateTextureAsync` and SocialService `PromptRateExperienceAsync` (split from item 339).
343. [x] **Floating and sinking.** (#72) Terrain water lifts loose parts and slows them, fitted to 60 cases in Studio playtests: boxes, balls, cylinders, trusses, welded parts and pushed hulls. They fell through it.
344. [x] **Places saved by current Studios.** (#72) Studio keeps attributes of its own, such as one on Lighting, that stopped every client from starting.
345. [x] **Rising wedges.** (#91) A loose wedge under water turns over as it rises, as in Studio, since item 498. It rose level before (found in item 343).

Items 346 to 356 came from running the same scripts in Studio and here and comparing every answer.

346. [x] **Event order and deferred signals.** (#73) Handlers run newest connection first, and `Workspace.SignalBehavior` decides whether they run at once or at the next resumption point, with Studio's limits on events that fire themselves.
347. [x] **Tree and change events.** (#73) ChildAdded, DescendantAdded, AncestryChanged and their removal forms, and every property's changed signals, fire in Studio's order and under Studio's names.
348. [x] **Copied arguments.** (#73) Tables that pass through remotes and bindables arrive as Studio delivers them: lists keep only their numbered items, other keys become strings, and metatables are lost.
349. [x] **Engine-made objects.** (#73) Animation tracks, data stores and other objects the engine returns are instances with Studio's class names and errors, and raycast results are values of their own type.
350. [x] **Humanoid movement.** (#73) Walking, stopping, turning, jumping and falling follow Studio frame by frame on flat ground, and NPCs no script touches fall and stand up.
351. [x] **Contact friction and landings.** (#73) Contacts weigh friction and elasticity by FrictionWeight and ElasticityWeight, bodies that land flat do not start to spin, and free fall steps as Studio's does.
352. [x] **Material densities.** (#73) Each material has the density Studio gives it, and Water its friction.
353. [x] **Studio replay tests.** (#73) `cargo test --test studio` replays 403 answers recorded in Studio and fails on any difference not listed, with its reason, in [`differs.txt`](../tests/studio/differs.txt).
354. [x] **Animation fades and tween steps.** (#74) A track's weight fades in and out over its fade time, tracks of every priority share a joint by weight, clips load a frame late, and tweens step after Heartbeat, all as recorded in Studio.
355. [x] **Hard landings and stacks.** (#87) A body sinks into the floor for a frame before it bounces, parts rest up to 0.05 studs inside each other, and blocks that land at up to 960 studs a second bounce as high as Studio's. Tall towers and heaps still settle in their own way.
356. [x] **Characters on edges, steps and landings.** (#87) A humanoid overshoots when it lands and stands on a ledge until its root is over 0.8 studs past the edge, as in Studio, and the generated R6 rig is Studio's.
357. [x] **Servos, limits and swings.** (#74) Servos and align movers pull as critically damped springs, limits bounce by Restitution, movers share one force limit among their axes, and swinging bodies lose the speed they lose in Studio.
358. [x] **Moving welded parts.** (#74) Setting CFrame moves the whole assembly and Position or Orientation one part alone, with C0, C1 and the events Studio showed, and joints place their parts when they start to hold.
359. [x] **Studio's paths.** (#74) Waypoints, corners, jumps, climbs, doors, costs and the snapping of the start and goal match 60 paths recorded in Studio.
360. [x] **Blocked waypoints.** (#74) Blocked, Unblocked and `CheckOcclusionAsync` name the waypoints Studio names.
361. [x] **GUI sizes without a screen.** (#74) ScreenGuis, SurfaceGuis, BillboardGuis and the Camera measure on the server as in Studio, and world GUIs on clients from the camera.
362. [ ] **Paths over uneven ground.** Slopes, bumps and turned walls follow Studio's mesh since item 481. Paths with costs, links and climbs do since items 490 to 495. Smooth terrain does since item 499, and jumps from slopes since item 507. Open: the ground beside some edges at multiples of 64 studs, and the other routes `tests/studio/differs.txt` lists.
363. [x] **Studio's random numbers.** (#75) `Random` and `math.random` draw Studio's numbers for a seed in every form of range, and shuffle as it does.
364. [x] **Exact arithmetic.** (#75) Vector and CFrame products, inverses, rotations, `Lerp`, `lookAt` and the rest give Studio's 32-bit results to the last bit in all but a few odd cases. Limbs and welded parts no longer stretch over a long run.
365. [x] **Operators and arguments of datatypes.** (#75) Every operator between every pair of datatypes, and every method with wrong arguments, answers or fails in Studio's words.
366. [x] **CFrames in properties.** (#75) Parts, joints, attachments, bones, tools and cameras each tidy an assigned CFrame in their own way, as recorded in Studio, and ignore or replace one that is not finite.
367. [x] **Number limits.** (#75) 1,003 numeric, vector and color properties clamp, round, ignore or keep odd values as Studio does. They were swept with NaN, infinity and extremes.
368. [x] **Class defaults.** (#75) Every readable property of the 666 classes Studio lists starts with Studio's value, or refuses to be read in its words.
369. [x] **Closed properties.** (#75) The place's scripts get Studio's error for the 877 reads and writes that the engine, a capability or read-only access refuses. Tests can still set them.
370. [x] **Camera angles.** (#75) DiagonalFieldOfView and MaxAxisFieldOfView follow Studio's formula, whose diagonal leaves out a square root.
371. [x] **More replayed answers.** (#75) `cargo test --test studio` replays 3,320 recorded cases, up from 403 at first. They cover operators, arguments, rotations, odd values, class defaults, methods and humanoid states.
372. [x] **Humanoid states.** (#75) A humanoid changes state once a frame with Studio's timing and order of events, for every `ChangeState`, disabled state, `Jump`, `Sit` and `PlatformStand`.
373. [x] **Deaths and necks.** (#75) Death leaves the joints and collisions Studio leaves on R6 and R15 rigs. `RequiresNeck` kills on a lost head, torso or neck joint, and Health clamps as in Studio.
374. [x] **Seat order.** (#75) Sitting and standing up set Occupant, SeatPart, Sit, the SeatWeld and the state in Studio's order and place, on both rigs.
375. [x] **Method answers.** (#75) 946 methods, called on fresh objects with twelve kinds of arguments, return or refuse as Studio does in all but 8. Methods whose answers depend on the session were left out.
376. [x] **Characters under streaming.** (#75) A character's body parts always reach every client. Before, a far one could arrive with only its Humanoid.
377. [x] **Near planes.** (#75) A client's current camera has its near plane 0.1 studs away and any other camera 0.5, and screen rays start on it.
378. [x] **References from outside the place.** (#76) A Weld, ObjectValue or any other instance not yet in the place reads back the part it was given. In a loaded place, `weld.Part0` read nil until the weld had a parent.
379. [x] **Wrong values in writes.** (#76) All 2,366 properties of the classes a script can create were written with 27 kinds of values. Type is checked before read-only access, enum numbers, bools and strings convert, and errors match Studio's in all but 4 properties.
380. [x] **Change reports.** (#76) For 1,931 properties, a write reports the same names in the same order as in Studio, in all but one. 224 differed before.
381. [x] **Linked properties.** (#76) TextScaled and TextWrapped, VehicleSeat's whole and fractional controls, LookAtPosition, PrimaryAxisOnly, IgnoreGuiInset and the tangent and drag axes move together as in Studio.
382. [x] **Wires in the place.** (#76) A Wire connects only when it and both ends are in the place and no other wire joins the same pins, and reports Connected when Studio does.
383. [x] **Unset physical properties.** (#76) `PhysicalProperties.new` with one value that is no material gives Studio's empty value, which clears CustomPhysicalProperties. HumanoidDescription accessory lists keep only IDs.
384. [x] **Replayed writes and reports.** (#76) `cargo test --test studio` now also replays the property sweeps, more than 6,400 recorded cases in all.
385. [x] **GUI layout as in Studio.** (#77) Lists, grids, tables, flex, constraints, padding, scale, automatic sizes and scrolling canvases follow what Studio does with 1,060 random trees of GUI objects: 943 come out the same to four digits.
386. [x] **Text measured as in Studio.** (#77) `GetTextSize`, `GetTextBoundsAsync`, `TextBounds` and automatic sizes use the character widths and kerning of 199 faces of Roblox's fonts, recorded from Studio, instead of one width for every character.
387. [x] **Line breaks as in Studio.** (#77) Wrapping, broken words, trailing spaces, tabs and rounding follow Studio's, so 98% of 2,390 recorded texts have the same size.
388. [x] **TextScaled and TextTruncate.** (#77) The scaled size is the one Studio picks, within UITextSizeConstraint and UIScale, and lines are cut short with an ellipsis where Studio cuts them.
389. [x] **Rich text sizes.** (#77) Fonts, weights, sizes and capitals in tags change what a text measures, and malformed rich text raises Studio's error.
390. [x] **Replayed client scripts.** (#77) `cargo test --test studio` now also replays LocalScripts, with the GUI trees and texts above.
391. [x] **Parts made on a client.** (#78) Loose parts a client's script creates fall, collide and fire Touched on that client only.
392. [x] **Client queries.** (#78) A client's raycasts and overlaps meet the parts as that client made, moved or destroyed them.
393. [x] **Characters in their client's view.** (#78) A character walks through doors its client opened and stands on platforms its client made, on the server too.
394. [x] **LocalScripts moving their character.** (#78) CFrame, velocities, impulses, PlatformStand, Sit, HipHeight and Health of 0 written by a character's client act on the server.
395. [x] **Held still by a client.** (#78) What a client anchors or destroys in its own copy waits on the server until let go.
396. [x] **Automatic network ownership.** (#78) Loose parts belong to the nearest player until SetNetworkOwner picks one.
397. [x] **Server pushes on client-owned assemblies.** (#78) The server's impulses, `Move` and `ChangeState` do nothing to what a running client simulates.
398. [x] **Velocity and RotVelocity.** (#78) Velocity is a part's own at its center, and every velocity write sets the whole assembly's, with Studio's change reports.
399. [x] **FloorMaterial by state.** (#78) It reads Air in states where the humanoid does not hold itself up, and still tells the floor for an anchored character.
400. [x] **Conveyor belts and turntables.** (#78) A fixed part's velocity carries and turns the loose parts and characters on it.
401. [x] **Throwing floors.** (#78) A fixed part whose velocity points up throws what lands on it.
402. [x] **Moving platforms.** (#78) Fixed parts that scripts or tweens move push loose parts out at any speed, where raised ones used to pass through them.
403. [x] **Character bodies.** (#79) Only a character's torso and head collide, as a box that turns with it, so doorways, ceilings and walls stop it where they do in Studio.
404. [x] **Springy legs.** (#79) A humanoid's legs hold it over the ground as Studio's do, frame by frame: steps up to its torso, landings, rising floors.
405. [x] **Edges and gaps.** (#79) A humanoid stands as far past an edge as in Studio, crosses narrow gaps, and stands between two levels.
406. [x] **Walk speed on slopes.** (#79) WalkSpeed runs along a slope, not across it, and a humanoid stands as high over a slope as over flat ground.
407. [x] **Walking into walls.** (#79) A wall turns a humanoid flat against it, and rubs.
408. [x] **Low crates.** (#79) A character steps over a loose part lower than its torso without moving it, and pushes taller ones.
409. [x] **Jump details.** (#79) A jump needs headroom, keeps its pace on its first frame, and rises as high as in Studio on R15 and R6 rigs and off seats.
410. [x] **Climbing reach.** (#79) Climbers catch trusses and ladders from as far as in Studio, hang where they caught hold, and step over the top.
411. [x] **Fallen bodies.** (#79) Fallen and ragdolled humanoids stay up on their legs, and platform-standing and seated ones drop onto their torso and bounce.
412. [x] **Services from the start.** (#80) The services Studio starts with exist on the server and on clients before anything asks for them, under Studio's names.
413. [x] **Core settings.** (#80) SetCore and GetCore keep, refuse and log what Roblox's CoreScripts do.
414. [x] **Client screens.** (#80) Cameras, ScreenGuis, their logs and collision groups answer on a client as in Studio.
415. [x] **Client recordings.** (#80) The replay test compares what LocalScripts answered in Studio, for nine recordings.
416. [x] **Dragger.** (#80) Studio's old part dragger keeps its order of calls, and SkateboardPlatform takes impulses.
417. [x] **Text that sizes its label.** (#80) A label with AutomaticSize measures its text in the room there is, as in Studio, and TextFits answers for that room.
418. [x] **Ratios with AutomaticSize.** (#80) An aspect ratio fits within the parent, not the space left beside the object, and one that sizes both axes counts its content last.
419. [x] **Values passed on.** (#81) Bindables, remotes and attributes copy, drop and rename what they carry as Studio does, for every type of value.
420. [x] **Packed CFrames.** (#81) A CFrame sent over the network loses the digits it loses in Roblox, and quarter turns none.
421. [x] **JSON to the letter.** (#81) HttpService writes numbers, escapes and the order of keys as Studio does, and accepts and refuses the same texts.
422. [x] **The old scheduler.** (#81) `wait`, `spawn` and `delay` resume on every other frame, and their capitalised spellings exist.
423. [x] **Globals beyond the reference.** (#81) `version`, `stats`, `ypcall`, `printidentity`, `CellId`, `DockWidgetPluginGuiInfo`, `PluginManager` and debug's heap functions answer as they do for a script in Studio, libraries are frozen and metatables locked. The reference omits most of these, so the coverage below does not count them.
424. [x] **Library arguments.** (#81) Every function of Luau's libraries answers 30 kinds of arguments as in Studio, errors included.
425. [x] **Datatype arguments.** (#81) So do the constructors, methods and operators of every datatype.
426. [x] **Keys and writes.** (#81) Reading or setting any key of a value gives Studio's answer, and curve keys and Path2DControlPoint can be written field by field.
427. [x] **User text.** (#81) `User.fromString` and `ToString` use Roblox's own form, and `User.fromId` takes a domain.
428. [x] **Localization contents.** (#81) `GetContents` writes the fields Studio writes in its order, and `SetContents` refuses what it refuses.
429. [x] **Replayed values.** (#81) `cargo test --test studio` also replays the libraries, members and crossings recordings, 2,067 more cases.
430. [x] **Query parameters.** (#82) RaycastParams and OverlapParams take, convert and refuse values as Studio does.
431. [x] **Exact casts.** (#82) Rays, and casts between blocks, wedges, corner wedges and balls, are solved exactly instead of by iteration, and match 245 cases recorded in Studio (`tests/studio/queries.luau`).
432. [x] **Query limits and errors.** (#82) Every spatial query checks its arguments in Studio's order and words, a sphere's radius limit included.
433. [x] **DataStore names.** (#82) Empty names and scopes, and ones over 50 characters, are refused.
434. [x] **Equipping in order.** (#82) Tools fire Equipped and Unequipped, move and gain their grip in the order Studio logged, with the rules for missing handles and limbs, two tools at once and NPCs.
435. [x] **Tool mice.** (#82) Equipped passes a Mouse that works on the player's client until the tool is put away.
436. [x] **Swapping tools.** (#82) Touching a loose tool puts the held one in the Backpack.
437. [x] **TouchInterest.** (#82) Parts that are listened to hold a TouchTransmitter, and destroying it silences them.
438. [x] **NPC owners.** (#82) The nearest player within 1,000 studs owns an NPC, and in Play the server cannot change the state of one it does not simulate.
439. [x] **Corpses where they are simulated.** (#82) A dead NPC falls apart on its owner's client and stays whole on the server, and an anchored one until it is let go.
440. [x] **MoveDirection.** (#82) It is a unit vector of what Move was given, vertical part included, with its change signal, and zero during MoveTo.
441. [x] **Necks.** (#82) `Model:BreakJoints` kills a humanoid that had a neck at the next step, by the torso its RigType names, and an R6 rig's PrimaryPart is its Head.
442. [x] **Which prompts show.** (#83) Proximity prompts need the screen and a clear view, and the one nearest the middle wins its key, as Studio chose them.
443. [x] **Prompt keys.** (#83) `headless.key` presses the shown prompt that has the key, before any bound action, and prompt events fire in Studio's order.
444. [x] **Events within a tree.** (#83) Moving an instance under the same ancestor tells that ancestor's DescendantAdded and DescendantRemoving nothing, and each instance passes all ancestors before the next.
445. [x] **Hovering.** (#83) Click detectors notice a part that moves under a resting mouse, tell all ancestors when it is left, and see through nearly invisible parts.
446. [x] **Clicks.** (#83) A click needs the press and the release on one part, within reach of the HumanoidRootPart, and fires before the Mouse and UserInputService hear of it.
447. [x] **Meetings.** (#83) Touched and TouchEnded come in pairs, in Studio's order, and start over when a part's CanCollide, CanQuery or assembly changes.
448. [x] **What touches.** (#83) Terrain and parts whose groups do not collide are reported, and parts of one assembly are not.
449. [x] **Floors.** (#83) The part a humanoid stands on touches its HumanoidRootPart, as games that check for the root part rely on.
450. [x] **Default rigs.** (#84) Bodies made from a HumanoidDescription list their children in Studio's order, with its part classes, Body Colors, Animate and every attachment, value and joint.
451. [x] **Body Colors.** (#84) A BodyColors colors its model's limbs when it enters the model and when any of its colors changes, on both rigs.
452. [x] **Emotes on clients.** (#84) `PlayEmoteAsync` plays for a client's own character and refuses the server and other characters in Studio's words.
453. [x] **Joint parts and mesh sizes.** (#84) AnimationConstraint `Part0` and `Part1` give the parts its attachments are on, and a cloned MeshPart keeps its MeshSize and FluidFidelity.
454. [x] **Studio's climbing rule.** (#84) Humanoids climb what they face by Studio's fan of rays, so beams in the air are rungs, thin bars count only where a ray passes, and a jump goes back at 45 degrees.
455. [x] **Ground reach.** (#84) Legs catch and hold the ground at Studio's distances, so Freefall, Landed, Running and FloorMaterial change on Studio's frames, and legs that start inside a part no longer lift a character.
456. [x] **Characters against characters.** (#85) Characters stand on, push and climb each other by their colliding parts, and an anchored character is solid.
457. [x] **Walls and edges.** (#85) A humanoid that walks into a wall turns, rubs and slips round its edge as Studio's rigid bodies do.
458. [x] **Live body scales.** (#85) Writing BodyHeightScale and the other scale values resizes an R15 body, its attachments, hip height and accessories as in Studio, compared in 251 recorded cases.
459. [x] **Studio's accessory joints.** (#85) Accessories join by AccessoryRigidConstraint, AccessoryWeld or HeadWeld when they are parented to a character, scale with it, come off at Studio's place, and are picked up by touch.
460. [x] **First frames of a humanoid.** (#85) GetState, FloorMaterial, StateChanged and death of new, anchored, cloned and already dead humanoids, and of ones that do not evaluate their states, follow Studio in 202 recorded cases.
461. [x] **Jump frames.** (#85) Jumping lasts a whole frame, and FloorMaterial and Landed change on Studio's frames.
462. [x] **Impacts.** (#86) Blocks and balls leave the floor with Studio's speeds and spins, compared in 30 recorded impacts, and drops, slides and resting depths follow Studio's.
463. [x] **Adaptive stepping.** (#86) Loose assemblies take one, two or four steps a frame by their speed and size, and four after a script moves them or when they are part of a character, so falls land on Studio's frames and only very fast parts pass through thin floors.
464. [x] **Continuing contacts.** (#86) Friction holds what lies on a slope, piles stand still, and bodies that touch fall asleep and wake together.
465. [x] **Limp bodies.** (#86) Humanoids that fall, ragdoll, sit without a seat, stand on a platform or enter Physics keep their momentum and tumble as rigid bodies, frame by frame as in Studio.
466. [x] **Falling over and getting up.** (#86) A humanoid that leans past 45 degrees falls, a ragdoll gets up once it lies still, and getting up turns the body as Studio's does.
467. [x] **Motors on limp bodies.** (#86) Motor6Ds go on posing the limbs of dead, ragdolled and Physics characters.
468. [x] **Steep slopes.** (#86) Characters slide down slopes over MaxSlopeAngle at Studio's speeds, on the average of the ground their legs find.
469. [x] **MoveTo rules.** (#86) Writing WalkToPoint or WalkToPart starts a walk, destroyed goals end it, and MoveToFinished comes on Studio's frames, also for seated, anchored and dead humanoids.
470. [x] **Floors that throw.** (#86) A floor whose velocity points up throws what lands or lies on it, with the bounce Studio gives.
471. [x] **Weight on loose bodies.** (#86) What a character stands on or pushes is held and pushed in one step, so crates no longer hop when stepped on.
472. [x] **Movement events.** (#87) `Humanoid.Running` and `Climbing` fire on Studio's frames with Studio's speeds: at the start of a frame, on changes of over a twentieth, and on entering and leaving their states.
473. [x] **Parts in a character's model.** (#87) Fixed and loose parts that only share the character's model block it, hold it up and are pushed like any others. Anchored ones no longer move with the character.
474. [x] **Welded cargo.** (#87) Solid parts welded to a character collide with walls, ceilings, floors and loose parts at their own shape, and turn it when they catch on something.
475. [x] **Bouncing off ceilings.** (#87) A jump into a low ceiling bounces off it with both parts' elasticity, frame by frame as in Studio, and a jump without headroom drops for two frames.
476. [x] **Landing.** (#87) The legs give as much as Studio's in the frame a fall ends.
477. [x] **Overlapping parts.** (#87) Parts that overlap leave each other at once wherever they are, also in the air: the way, the share of each by its mass, and whole stacks as in Studio.
478. [x] **The weight of the dead.** (#87) A humanoid's death makes its root weigh 10. A massless part's `Mass` is 0 unless it is its assembly's root, and `AssemblyMass` follows a change at once.
479. [x] **Falling apart.** (#87) Limbs keep their character's speed when it breaks, what joins a dead body's parts later breaks at the next step, and bodies that never had a head and a torso stay whole.
480. [x] **Bodies that keep their joints.** (#87) With `BreakJointsOnDeath` off an R15 body stands or topples as in Studio, its root pushed out of it. Bodies high above the origin take their pose exactly.
481. [x] **The navigation mesh.** (#88) Floors are cut into the polygons Studio's Show Navigation Mesh draws, in tiles of 64 studs, and routes are searched over them as Detour does. On 120 random maps kept out of the work, 443 of 480 routes come out as Studio's: 348 of 360 among upright blocks and 95 of 120 among turned ones. On the maps the rules were worked out from it is 2,681 of 2,748.
482. [x] **Ways too narrow.** (#88) An agent needs twice its radius between two walls, and passes any plank whose side falls away.
483. [x] **Jumps in a route.** (#88) Jumps cost 4 times a walk, begin and end by the agent's radius, land on islands a stud wide, and are chosen as in Studio where several cost the same.
484. [x] **Paths kept between searches.** (#88) What a search finds out about the ground serves the next one until a part there changes: 40 long routes take 0.3 s in place of 0.7 s.
485. [x] **Which jumps there are.** (#89) Jumps between two pieces of ground are looked for from the edge Studio starts at, over the same gaps, heights and walls, and listed in its order, so two equal ones are told apart as it does.
486. [x] **Ground too small to walk on.** (#89) Tops of fewer than 8 square studs are left out of the navigation mesh, and no jump lands there.
487. [x] **Outlines to the digit.** (#89) Outlines are simplified and polygons joined with Recast's own arithmetic, turned blocks fill the columns Studio gives them, and start and goal move onto the mesh as Detour moves them.
488. [x] **Routes on maps not seen before.** (#89) On 160 random maps kept out of the work, 624 of 640 routes come out as Studio's: 475 of 480 among upright blocks and 149 of 160 among turned ones. The version before the navigation mesh had 410. `tests/studio/maps.luau` replays them, with 160 maps more.
489. [x] **Corners passed straight.** (#89) A route that touches a corner without turning keeps clear of it on the side Studio picks, and the first bend after a jump turns from where the jump began.
490. [x] **Costs on the mesh.** (#90) The navigation mesh is divided by material and by modifier label as Studio divides it, and routes weigh each piece by its cost. On random maps kept out of the work 315 of 320 routes come out as Studio's. `Costs.Jump` prices jumps.
491. [x] **PassThrough zones.** (#90) A zone takes out what stands inside it, stud by stud, and leaves what sticks out, as Studio does. Before, parts whose centers lay inside the zone went away whole.
492. [x] **Ground on wedges and unions.** (#90) Slopes, corner wedges, turned blocks and unions fill the studs they fill in Studio. On random maps of slopes kept out of the work 233 of 320 routes matched when first measured; the rule for steep slopes found from the misses brought that to 264. The older version had 37 of 320 on another such set.
493. [x] **Links on the mesh.** (#90) PathfindingLinks join the mesh by Detour's rules, with Studio's limits on where they may end. On random maps kept out of the work 315 of 320 routes match. Links kept outside the Workspace do not count here, and do in Studio.
494. [x] **Climbs on the mesh.** (#90) Each column of a truss can be climbed by the rules Studio showed: how high, how near to the ground, and which other ground rules it out. On random maps kept out of the work 305 of 320 routes match, 108 of the 118 that climb among them.
495. [x] **Truss sizes.** (#90) A TrussPart keeps the longest side it is given and is 2 studs across, as in Studio. Any size was taken before.
496. [x] **Smooth terrain's surface.** (#91) Rays, casts, parts and characters meet the surface Studio builds from the voxels, with each material's shape and the material Studio names. All 3,888 heights and 4,096 rays on random mixed ground agree to a hundredth of a stud. Before, terrain was boxes, one to a column.
497. [x] **Fills as voxels.** (#91) Every fill writes the voxels Studio writes, and refuses the materials, sizes and regions it refuses. Before, fills were shapes kept beside the voxels.
498. [x] **Water by shape.** (#91) Water lifts and slows a part as eight blocks, each by its depth, so wedges turn and long parts right themselves as in Studio. 414 of 433 cases agree to within 2%.
499. [x] **Paths over smooth terrain.** (#91) The mesh over terrain is filled, cut and labelled as Studio's. On ten random hill maps kept out of the work 215 of 240 routes match.
500. [x] **Swimming by strokes.** (#91) Swimmers float, stroke, turn and leap out of the water by the forces measured in Studio, and swim once water reaches the torso. Before, they moved at a fixed speed.
501. [x] **Paths and tweens that end.** (#91) Paths and tweens a script lets go of leave memory, and the heap is collected whole as it fills. Before, each one stayed, and some 10,000 filled the default heap.
502. [x] **Discarded objects with listeners.** (#91) An object without a parent that a script lets go of leaves memory with its listeners, unless they refer to it. Before, it stayed until `Destroy`, about 3.5 KB each.
503. [x] **Narrow ways over terrain.** (#92) Agents wider than a stud are kept out of narrow passages between edges that do not join, and no route turns back over the side it came in by. Before, 65 of 600 trips through three tight places found a way where Studio has none, or the other way round; now one does. On ten new hill maps 216 of 240 routes match.
504. [x] **Steps between waypoints on slopes.** (#92) The first step of a stretch goes by the distance in space, later ones by the distance seen from above, and crossings between tiles are rounded as in Studio. Before, waypoints near some bends were missing or 0.2 studs off.

505. [x] **Ground on turned slopes.** (#92) Studs whose middle a slope goes right through go to the side Studio gives them, a part fills only studs its bounds reach, and ground too low to stand on ends the ground beside it. On 25 random maps measured stud by stud, 20 match everywhere; each of the others is off around one spot.
506. [x] **Material of level ground.** (#92) Where parts of different materials end at the same height, the path is on the one Studio puts first of all 45. Before, the smaller part won.
507. [x] **Jumps from slopes.** (#92) Jumps start and land on the mesh's surface and join the ground Studio joins them to. On 80 random maps of slopes that were not used to find the rules, 288 of 320 routes match waypoint for waypoint.
508. [x] **Paths that start at an edge.** (#92) A path that begins exactly where a jump does goes over without a Jump waypoint, as in Studio.
509. [x] **Layouts kept until something changes.** (#93) Reading an object's position, size or TextBounds no longer lays the interface out again each time. Reading 300 objects of a scrolling shop 20 times took over 100 seconds and now takes 2, start included. A change lays it out afresh, and so does each frame of a style's transition.
510. [x] **Tables as in Studio.** (#93) Columns, rows, limits and ratios in UITableLayout follow 2,400 random tables laid out in Studio. Of 1,200 that were not used to find the rules, 1,167 match.
511. [x] **What table cells hold.** (#93) A cell's contents make its row taller, a row that sizes itself reads as 0 × 0 while its cells keep their places, and a parent that sizes itself measures the table without filling it out. With ColumnMajor it counts the columns end to end, as Studio does.
512. [x] **Scroll bars and automatic canvases.** (#93) A ScrollingFrame with AutomaticCanvasSize leaves room for the bars its insets keep, for its own size and for members that size themselves.
513. [x] **Members of flexing lists.** (#93) A member that sizes itself drops the scale of its Size along that axis, measures again for the length flexing gives it and, in a list that wraps, is measured on one line.
514. [x] **Text in objects that size themselves.** (#93) Wrapped text counts the lines that fit its height, a line gives up one space to fit, text inside a scaled object counts with the scale once more, and text with no room across takes one letter a line inside a layout.
515. [x] **Padding and least sizes.** (#93) A UIPadding goes around a UISizeConstraint's MinSize, and an object that grows to hold its children does not add its padding twice.
516. [x] **Realistic interfaces.** (#93) Interfaces of cards, bars, lists, grids and scrolling frames, as games build them, are compared with Studio beside the random trees. Of 900 small ones that were not used to find any rule, 877 have every object within a pixel, and of 130 larger ones 119. Of the 400 larger ones used to find the rules, 191 were off at first and 53 still are.
517. [x] **Automatic localization without a Translator.** (#93) Reading localized text no longer makes and destroys a Translator, which threw the layout away at every read.
518. [x] **Joints in Studio's steps.** (#94) Jointed bodies take one, two or four steps a frame by the rule measured in Studio, a joint holds and a limit acts only as each begins, and swings on ropes, rods, ball sockets and hinges lose height within 0.03 studs of Studio's.
519. [x] **Joints that start apart.** (#94) Attachments made apart come together at Studio's pace, shared by the bodies' mass, misaligned ones turn into place, and a universal joint keeps its axes perpendicular.
520. [x] **Motors, winches and friction.** (#94) MotorMaxAcceleration, WinchForce, rod angle limits, AlignType and reaction forces act, a hinge under load rubs, and align movers keep only the speed toward their target.
521. [x] **Tweens as Studio plays them.** (#94) Replaying, pausing, taking over each other's properties and delays give the states Studio recorded in 136 of 137 cases.
522. [x] **Explosions as Studio sets them off.** (#94) Which joints break, in what way, and who dies match Studio in 80 of 81 cases.
523. [x] **Track events in order.** (#94) Markers, keyframes, loops and stops come in Studio's order, forward and backward, in 122 of 127 cases.
524. [x] **Joints and movers replayed.** (#94) 289 setups on every constraint and mover are compared with Studio; 242 of them follow it, among them 41 of 60 with random settings.
525. [x] **Characters load in Studio's order.** (#95) CharacterRemoving, the Backpack, CharacterAdded, the appearance, the PlayerGui, the Workspace and the spawn come in the order Studio recorded, with either signal behavior, when a script loads, sets, destroys or kills a character. All 32 recorded cases match, and so do the same cases with deferred signals, which were recorded only to check the result.
526. [x] **Where characters start.** (#95) On the middle or a random place of a spawn by its size, on top of what stands there, facing its way, or 100 studs up without one.
527. [x] **StarterCharacter and StarterHumanoid.** (#95) A model in StarterPlayer stands in for the avatar, and a Humanoid there gives its properties and children. 29 of 30 recorded cases match; in the other the body is still settling, at another height in each recording.
528. [x] **Tools changing hands.** (#95) Every way to equip, drop, unequip and destroy a tool, from inside its own Equipped handler too, and while characters load, die and go, in Studio's order: 71 cases, and the same with deferred signals.
529. [x] **Falling out of the world.** (#95) Models, tools and accessories go with their last part, models with a Humanoid stay and die, and old characters are destroyed a second after they leave.
530. [x] **A PrimaryPart that leaves its model.** (#95) The model keeps its pivot as WorldPivot and loses its PrimaryPart, in Studio's order of signals.
531. [x] **One stream from the server.** (#96) Remote messages and changes to properties, names, attributes, tags and the tree reach a client in the order the server first made them, after PreRender in the next frame, with the values they have when it is sent. 169 recorded cases of a server script and a LocalScript cover this and the next six items: all match, and so do 167 with deferred signals.
532. [x] **Instances arrive one by one.** (#96) Each comes without its children, which follow it, and references to what has not come are set once it does. One that left and comes back is the same instance, with what the client put in it.
533. [x] **What the server destroys.** (#96) A client's copy is destroyed with it, children by themselves and in turn, while what the client's scripts put there stays whole. What only left its parent is not destroyed, and can still be sent through a remote.
534. [x] **Characters reach a client in Studio's order.** (#96) The Backpack, then the empty model, CharacterRemoving, the old interfaces, CharacterAdded, Character and the new interfaces.
535. [x] **Messages that waited for a listener.** (#96) The first connection gets them before Connect returns, Once takes one and loses the rest, and Wait leaves them.
536. [x] **BindToRenderStep twice and inside.** (#96) A name bound twice runs twice and goes with one unbind, and what is bound during the step still runs if its priority is to come.
537. [x] **Tag signals in order.** (#96) CollectionService tells of each instance right after its DescendantAdded or DescendantRemoving, not after the whole branch.
538. [x] **Corpses a client simulates.** (#96) The HumanoidRootPart of a dead R15 body meets its own limbs there as on the server, so the body stays standing, as 23 of 24 did in Studio.
539. [x] **Legacy hinges.** (#97) Rotate, RotateV and RotateP hold their two parts and turn them: freely, at the speed or to the angle that the inputs of Part0's surface ask for, constant or as a sine. Studio's answers in 64 of 65 cases are matched by the new `hinges` recording.
540. [x] **Seats that drive.** (#97) A VehicleSeat's Throttle pushes the wheels on its Rotate hinges with 1,000 times its Torque up to its MaxSpeed, and brakes above it.
541. [x] **Seats that steer.** (#97) Steer turns the wheels of either side against each other or brakes the inner ones, by the car's turn and its TurnSpeed, and a car that drives straight is kept from turning. The new `vehicles` recording holds 188 cars, 120 of them with settings chosen at random after the law was found: 187 match, and 119 of those 120.
542. [x] **Coasting.** (#97) Without Throttle and Steer a seat brakes its wheels, less so below 10 radians a second.
543. [x] **Hinges a seat sees.** (#97) `AreHingesDetected` counts only what the seat can drive: active Rotate hinges on its unanchored assembly whose axis is within 36.87 degrees of its right.
544. [x] **Fast spins.** (#97) Bodies may spin faster than 188 radians a second, as wheels and blown-up parts do in Studio.
545. [x] **Cars at rest.** (#97) Hinged bodies that touch something step finely, so a car stands still on its wheels instead of hopping.
546. [x] **Round wheels.** (#97) The side of a cylinder touches straight below its axis, so one that lies still does not start to roll.
547. [x] **Movers on heavy bodies.** (#97) LinearVelocity and AngularVelocity with an infinite force reach their speed at once however heavy the body is.
548. [x] **JoinToOutsiders welds.** (#97) It makes Welds whatever the surfaces, as in Studio, where only MakeJoints makes hinges and motors, and a Motor surface's joint there is a RotateV.
549. [x] **The order in which a player leaves.** (#98) The character goes first, then the PlayerGui, then `Team.PlayerRemoved` and `PlayerRemoving`, then the player, with immediate and with deferred signals. `PlayerRemoving` used to fire first, and `CharacterRemoving` twice.
550. [x] **PlayerExitReason.** (#98) `PlayerRemoving` passes CreatorKick for a kick, Unknown for a script that removes the player, and whatever `headless.leave(player, reason)` is given.
551. [x] **Scripts that remove a player.** (#98) `player:Destroy()` and `player.Parent = nil` make it leave, with every event. They used to take it out of the tree and nothing more.
552. [x] **Who is still listed.** (#98) In `PlayerRemoving` the player is still in Players and on its team, but `GetPlayers`, `GetPlayerByUserId`, `GetPlayerFromCharacter`, `NumPlayers` and `Team:GetPlayers` leave it out, and it owns no parts.
553. [x] **Characters of players who left.** (#98) They leave the tree and are destroyed about a second later, still holding their tool. They used to be destroyed at once.
554. [x] **Players who left stay out.** (#98) Their Parent is locked, Team refuses with Studio's message and becomes nil, `Character` stays nil, and `LoadCharacter` and `InvokeClient` raise Studio's errors.
555. [x] **Seats and tools when a character leaves the Workspace.** (#98) The seat is freed and the tool unequipped after `Workspace.ChildRemoved` and before `AncestryChanged`, not ahead of both.
556. [x] **`Player:Clone()` returns nil.** (#98)
557. [x] **HasAppearanceLoaded.** (#98) It stays true once an appearance has loaded, whatever Character is set to, and is false only while `LoadCharacter` makes a new one.
558. [x] **Pose easing.** (#98) Poses ease as Studio's do: Cubic with In and Out the wrong way around and CubicV2 the right way, Constant by its direction, and Bounce and Elastic with Studio's InOut halves.
559. [x] **Rotations between keyframes.** (#98) They blend as rotation vectors, and clips of even Linear steps are read as evenly spread keyframes, as in Studio.
560. [x] **Poses and their joints.** (#98) A Pose needs its parent Pose to name the joint's Part0, so parts that share a name are posed apart, and Poses directly under a Keyframe pose nothing.
561. [x] **Missing poses.** (#98) A Pose with no weight counts as missing, and a part that joins in after the first keyframe is not posed before.
562. [x] **Mixing rotations.** (#98) Tracks' rotations add up in Studio's order and by its weights. 200 random mixes recorded after the rules were set all match.
563. [x] **Curve animation timing.** (#99) CurveAnimations are read 30 times a second, and their length counts what is inside Folders, as in Studio.
564. [x] **RotationCurve tangents.** (#99) Cubic keys follow their tangents, and saved places, clones and clients keep them.
565. [x] **Curve animations' joints.** (#99) Folders find their joints as in Studio, parts that share a name included, and one without a Rotation curve leaves the rotation to other tracks. 240 random clips and mixes recorded after the rules were set all match.
566. [x] **Curve animations that do not load.** (#99) What a Folder may not hold raises Studio's errors, and `RegisterActiveAnimationClip` is refused in Play.
567. [x] **Curve animation events.** (#99) Markers fire where Studio fires them, `KeyframeReached` fires with End, and `GetTimeOfKeyframe` refuses.
568. [x] **Curve animations as KeyframeSequences.** (#99) `GetKeyframeSequenceAsync` nests Poses as Studio does, with NumberPoses and markers.

569. [x] **Streaming by regions.** (#99) Clients load 64-stud regions around their foci as Studio does, height included, and drop them by its distances, instead of measuring studs from the focus. Ten recordings of streamed places replay: 434 cases, of which nine differ, each listed with the reason.
570. [x] **What comes together under streaming.** (#99) Assemblies, constrained mechanisms and Atomic models are measured by Studio's spheres and boxes, and anchored parts they are joined to come along. In a random world recorded after the rules were set, 48 of 49 looks match.
571. [x] **Regions kept after a jump or a request.** (#99) What is next to the place a player jumped from, and what `RequestStreamAroundAsync` loaded, stays for 5 seconds.
572. [x] **Joints and containers under streaming.** (#99) A joint inside a part comes and goes with the parts it joins, a far part arrives to hold a near one, and a part moved into one that a client lacks waits for it.
573. [x] **Returning instances.** (#99) What streams back in is the same instance with the server's state, and a model's PrimaryPart is nil while it is away.
574. [x] **Springs whose ends meet.** (#99) A SpringConstraint under a tenth of a stud long pushes nothing, as in Studio. Before, two parts at the same place froze there for good.
575. [x] **Streaming large places.** (#99) 8,000 parts that stream around a moving focus take a tenth of the time they took.
576. [x] **Terrain of each client's own.** (#100) A LocalScript's fills, writes and blasts change only its client's terrain, which its queries, character and parts meet. What the server writes replaces it.
577. [x] **How terrain edits travel.** (#100) The server sends the whole box that an edit wrote, by blocks of 128 studs where anything changed, and a Clear empties the blocks that it ever wrote in.
578. [x] **Terrain streaming.** (#100) With StreamingEnabled, each client holds the terrain around its foci by the regions Studio loads, and loses its own edits where terrain streams out.
579. [x] **Terrain edits take a step.** (#100) Queries and collisions meet an edit from the next physics step on, as in Studio, while ReadVoxels sees it at once.
580. [x] **Parts in their owner's world.** (#100) A loose part that a player owns rests on what that player's client has: its terrain, the parts its scripts made or moved, and nothing where they took one away.
581. [x] **Parts inside the ground.** (#100) A part is pushed out of terrain for as long as any of it is through the surface, and falls when all of it is under.
582. [x] **Craters with soft edges.** (#100) An Explosion carves a ball of Air, whose edge leaves voxels partly full, on a client in its own terrain. Water stays.
583. [x] **Ownership that grows.** (#100) A player takes on loose parts within some 13 studs two seconds after joining and farther ones as time goes by, up to 1,000 studs after 75 seconds.
584. [x] **Pictures of GUIs in the world.** (#104) SurfaceGuis and BillboardGuis in those pictures, behind and in front of parts, lit by LightInfluence and Brightness, within MaxDistance, or over everything with AlwaysOnTop. ScreenGuis are item 588.
585. [x] **The rest of the world in pictures.** (#113) The grass on terrain is items 661 to 663. Parts are item 595, their pictures item 601, terrain items 618 to 622, highlights and adornments items 631 to 635, and clothing and SurfaceAppearances items 638 and 639.
586. [x] **Clouds in pictures.** (#109) The Clouds under Terrain, by Cover, Density and Color, lit by the sun, moved by GlobalWind and taking light from the ground, in Studio's shapes where it's installed. Skies are items 628 to 630, lights, air and post effects items 600 to 604, and particles items 611 to 616. What is left to measure is item 644.
587. [x] **Sound output.** (#110) What a client hears, mixed to an audio file: Sounds and the Audio API with volume, speed, distance and effects, items 645 to 654.
588. [x] **Pictures of the interface.** (#101) `headless.screenshot` draws a player's ScreenGuis without Studio: frames, borders, corners, gradients, strokes, shadows, groups, clipping, rotation and scroll bars, compared with Studio's captures pixel by pixel.
589. [x] **Text in pictures.** (#101) Glyphs are drawn from the outlines of Studio's fonts, fitted to the pixels and placed as Studio does, with rich text, strokes, right-to-left scripts and emoji.
590. [x] **Images in pictures.** (#101) Every ScaleType, ImageRect, tint and resampling, from Studio's own textures, `<id>.png` files in `--assets`, `headless.images` and EditableImages.
591. [x] **Screenshots for agents and games.** (#101) `take_screenshot` returns a player's screen to an MCP client, and `--screenshots` keeps what a game's CaptureService takes and shows it in the game's images.
592. [x] **Old frame and button styles.** (#101) Children and text of a Frame or button with a Style such as RobloxRound are laid out inside its edge.
593. [x] **Truncation within a word.** (#101) AtEnd cuts a line within a word when the piece it would drop is wider than the words it would keep.
594. [x] **Images of an object.** (#101) `Content.fromObject` keeps its EditableImage on ImageContent and the other content properties, through clones too.
595. [x] **Pictures of the world.** (#102) `headless.screenshot` draws parts of every shape from the player's camera, with colors, materials' mean colors, transparency, reflectance and Neon's glow, compared with Studio's captures pixel by pixel.
596. [x] **Sunlight in pictures.** (#102) The sun and moon by the hour, ambient light, exposure, soft shadows, highlights, and darker corners.
597. [x] **The sky in pictures.** (#102) Studio's sky with its sun and moon, the light it gives each side of a part, its reflections, and how little of both reaches under a roof.
598. [x] **Meshes and unions in pictures.** (#102) Game meshes, special meshes, trusses of each Style, and unions, which keep the colors and round sides of the parts they were made of unless UsePartColor.
599. [x] **Bodies in pictures.** (#102) Six-part characters with rounded limbs and heads from Studio's own meshes.
600. [x] **Lights in pictures.** (#103) PointLights, SpotLights and SurfaceLights light the world by their range, brightness, angle and side, with soft shadows when Shadows is on, compared with Studio's captures pixel by pixel.
601. [x] **Decals and Textures in pictures.** (#103) On every side of every shape, with their color, transparency, ZIndex, tile size and offset, and on parts that are otherwise clear.
602. [x] **Air in pictures.** (#103) Fog, and an Atmosphere's density, offset, haze, glare, color and decay over the sky and what is far away.
603. [x] **Bloom, blur and color correction in pictures.** (#103) Under Lighting or the camera, several at once as Studio combines them.
604. [x] **Sun rays and depth of field in pictures.** (#103) Rays spread from the sun and are cut off by what is in front of it, and what is nearer or farther than the focus blurs.
605. [x] **Textures of meshes in pictures.** (#103) MeshPart.TextureID and SpecialMesh.TextureId go by the mesh's own texture coordinates, in place of its color.
606. [x] **SpecialMeshes given a mesh.** (#103) Setting MeshId or TextureId turns MeshType to FileMesh first, with its signals, as in Studio.
607. [x] **Pictures of ViewportFrames.** (#104) What is in one, by its own light, Sky and camera, tinted and faded with its background, and only under a PlayerGui.
608. [x] **The view a ViewportFrame keeps.** (#104) It follows CurrentCamera, is copied by Clone and sent to clients, which the CurrentCamera isn't, and starts at the origin, 70 degrees high.
609. [x] **Outdoor ambient light under a roof.** (#104) With GlobalShadows, OutdoorAmbient reaches as far in as the sky's light, and Ambient is what is left further in.
610. [x] **BillboardGui.MaxDistance by depth.** (#104) It is compared with the distance along the way the camera looks.
611. [x] **Beams in pictures.** (#105) Width, curves, segments, textures and their modes, colors, transparency, LightEmission, LightInfluence, Brightness, ZOffset and FaceCamera, compared with Studio's captures pixel by pixel.
612. [x] **Particles in pictures.** (#105) What an emitter's particles look like and where they are as they age: size, squash, color, transparency, flipbooks, rotation, orientation, shapes, spread, speed, drag, acceleration, wind and locking to the part.
613. [x] **Trails in pictures.** (#105) The strip its attachments leave, with its width, colors, texture and FaceCamera.
614. [x] **Fire, Smoke and Sparkles.** (#105) Their particles by the counts, speeds, sizes and colors measured in Studio, counted by `headless.embers`.
615. [x] **Explosions in pictures.** (#105) The flash, the ring, the cloud, sparks and smoke, by their ages in Studio.
616. [x] **Emit and Clear from the server.** (#105) They reach the copy every client has, as in Studio.
617. [x] **Shade under low parts.** (#105) The sun and lamps are kept off by the sides of a part that face them, so a part that stands on the ground shades what is right under it.
618. [x] **Terrain in pictures.** (#106) The surface in the colors of its materials on top, on the sides and underneath, with how they blend, shine and take SetMaterialColor, compared with Studio's captures pixel by pixel.
619. [x] **Water in pictures.** (#106) WaterColor, WaterTransparency and WaterReflectance, how it hides what is deep or far away, what it mirrors, and its ripples.
620. [x] **Waves in pictures.** (#106) The water's surface goes up and down by WaterWaveSize and WaterWaveSpeed, with Studio's heights and lengths.
621. [x] **The materials of 2022.** (#106) Parts and terrain have the colors and the shine of the set of materials the place uses.
622. [x] **Material slots in pictures.** (#106) A slot's own color, and the bright pink of one that was reset.
623. [x] **Slots of the materials.** (#106) Slots 0 to 22 are the materials themselves, cells of the others read as Grass, and the errors are Studio's. They were empty before, and cells written by material read as slot 0.
624. [x] **Slots saved in the place.** (#106) The material slots and colors of a place file are loaded, and SetMaterialColor and SetMaterialSlot on the server reach its clients.
625. [x] **ReplaceMaterial from Air.** (#106) It fills the empty voxels of the region, as in Studio.
626. [x] **Thin haze.** (#106) The least Haze covers all below the horizon, and without any the Glare of an Atmosphere does nothing.
627. [x] **Decals on round tops.** (#106) Pictures on the Top of cylinders and balls are drawn, the way round they have in Studio.
628. [x] **Custom skies in pictures.** (#107) The six sides of a Sky, their clear pixels and SkyboxOrientation, and the light and the mirroring they give. A Sky with a side that can't be loaded is the default sky.
629. [x] **Sun and moon pictures.** (#107) SunTextureId, MoonTextureId and their angular sizes, JPEG files among them, and how the moon fades in the morning.
630. [x] **Stars in pictures.** (#107) StarCount and CelestialBodiesShown: as many and as bright as in Studio by the hour, each at a place of its own here.
631. [x] **Highlights in pictures.** (#107) Fill and outline with their colors and transparency, DepthMode, an Adornee, and which one counts when there are several.
632. [x] **Selection boxes in pictures.** (#107) SelectionBox, SurfaceSelection and SelectionSphere around parts and models, with LineThickness and SurfaceTransparency.
633. [x] **Handle adornments in pictures.** (#107) Boxes, spheres, cylinders with InnerRadius and Angle, cones, pyramids, lines, images and wireframes, with their Shading, in their own colors whatever the light.
634. [x] **Adornments on top.** (#107) AlwaysOnTop adornments are drawn over the finished picture by ZIndex.
635. [x] **Handles in pictures.** (#107) Handles of both styles and ArcHandles, as large on the screen wherever they are, as in Studio.
636. [x] **Captures without the interface.** (#107) What CaptureService takes with UICaptureMode None shows the world, and was black before. `Interface = false` does the same for `headless.screenshot`.
637. [x] **Changes on what just moved.** (#107) A property that a script sets on an instance in the same step as it gives it another Parent reaches the clients. They kept the old value before.
638. [x] **Clothing in pictures.** (#108) Shirts, pants and T-shirts on six- and fifteen-part bodies, over the colors of the body.
639. [x] **SurfaceAppearances in pictures.** (#108) Color, normal, roughness, metalness and emissive maps in each AlphaMode, with their tint, in place of the material. `CreateSurfaceAppearanceAsync` refuses to make one without any map, as in Studio.
640. [x] **What surfaces mirror.** (#108) How much of the sky each material shows by the angle it is seen at, its roughness and its distance, measured in Studio for all 41 materials of parts and 21 of terrain.
641. [x] **Low suns.** (#108) The sun and lamps shine far more off what they graze, and on rough surfaces over a wider place. They were too faint there before.
642. [x] **Glow of bright surfaces.** (#108) It starts where Studio's does, a little before a BloomEffect's Threshold.
643. [x] **Shade on round meshes.** (#108) A mesh that bulges out all over casts none on itself, and a mesh made while running casts none at all.
644. [x] **Clouds in more scenes.** (#111) Their light by the hour, Brightness, ambient light and the sky's, how fog and haze take them away, how they end between 6,000 and 7,000 studs up, and what they take from the ground, all against Studio, also in twelve scenes they weren't adjusted to.
645. [x] **Sound files.** (#110) MP3, OGG, WAV and FLAC files in the assets directory, samples from `headless.sounds` and the sounds Studio brings, with their lengths, which Sounds and AudioPlayers take.
646. [x] **Sounds in the world.** (#110) What each ear hears of a Sound in a Part or Attachment, by its RollOffMode and distances, from the camera or another listener, as measured in Studio.
647. [x] **SoundGroups and SoundEffects.** (#110) Volumes through nested groups, and the eight older effects in order of Priority, with the tails groups keep.
648. [x] **Audio API output.** (#110) AudioPlayers, speech and microphones through wires, emitters and listeners, mixers and splitters to AudioDeviceOutputs, with one or two channels.
649. [x] **Audio effects.** (#110) Studio's compressor, limiter, gate, distortion, tremolo, chorus, flanger, echo, equalizer and filters, compared with its analyzers.
650. [x] **Reverb and pitch.** (#110) AudioReverb with the reflections and decay measured from single clicks, and AudioPitchShifter in its three window sizes.
651. [x] **Sounds on every side.** (#110) The server's Play, Stop, Pause, Resume and TimePosition reach clients, and a client's reach the server unless RespectFilteringEnabled is set, with the events in Studio's order.
652. [x] **Sounds without a Sound.** (#110) `PlayLocalSound` and PlayOnRemove play what no script sees, and a Sound outside the place waits.
653. [x] **Audibility defaults.** (#110) An AudioEmitter without a curve fades as 4 studs over the distance, and Inverse is silent past its bounds, as in Studio.
654. [x] **Sound for agents and tests.** (#110) `headless.record` with levels, tones and WAV files, and the `record_sound` tool for MCP clients.
655. [x] **How bright pictures are.** (#111) The curve from light to a picture's levels, refitted to 512 grays under two lights, and the sky a little dimmer than what it lights with, as in Studio: in 56 pictures of random scenes the median offset is under 1 of 255 levels, except for the very brightest sky (2).
656. [x] **Nights by EnvironmentDiffuseScale.** (#111) The sky's own faint glow outside the day, in the colors it has in Studio by the hour, and the least light the moon and a low sun have, both by the square of the scale.
657. [x] **Studs, inlets and welds.** (#112) What each of a part's six surfaces covers it with on Plastic, on blocks, wedges, corner wedges, balls and cylinders. In 12 random scenes that nothing was fitted to, pictures are 1.2 of 255 levels from Studio's on average.
658. [x] **Axles of hinges and motors.** (#112) The yellow axle and gray disc in the middle of a side, lit as Studio lights them, with no shadow and through see-through parts.
659. [x] **Fine bumps of Plastic.** (#112) Read from the installed Studio and laid out as there on parts, slopes, unions, meshes and trusses: close up, light and dark lie where Studio has them (correlation 0.99) once a part starts at the same place, which Studio draws at random.
660. [x] **Pictures over bumps.** (#112) Decals and Textures lie flat over the studs and bumps of the part they are on.
661. [x] **Grass on terrain.** (#113) `Terrain.Decoration` and `GrassLength`: blades on Grass that faces up, with the sizes, leans, density by distance and by voxel, colors, light and shine measured in Studio.
662. [x] **Wind on grass.** (#113) `GlobalWind` moves the tips of its blades by 0.048 studs for each stud a second, up to 1.03, whatever their length.
663. [x] **Shadows of grass.** (#113) Soft ones near the camera. The share of a view's light that they leave is within 0.09 of Studio's in 20 views, from above and from the side, by four heights of the sun, calm and windy, for the shortest and the longest grass, and within 0.04 on average. How much blades shade each other was fitted to these views, the rest was not.
664. [x] **Corners leave the sun alone.** (#113) What stands close to a face keeps light from everywhere off it, but not the sun's: Studio's captures of plates over a floor give exactly all of it. It was darkened too before.
665. [ ] **What still differs in pictures.** Grass in strong wind under a high sun is too bright close up, and grass on a slope of exactly 45° too thin. The thin sides of a SurfaceSelection that faces away aren't shaded. The guide says what else does.
666. [x] **ForceField in pictures.** (#114) Parts and meshes of the ForceField material show in their own color where they are seen aslant and along what is just behind them. They weren't drawn before.
667. [x] **Glass in pictures.** (#114) Glass tints and bends what is behind it, mirrors the sky by angle and hides other see-through things behind it, by rules measured on panes and balls in Studio. It was drawn as a plain see-through part before.
668. [x] **The Soft lighting style.** (#114) It has the sun, shadows, sky and tones of the Realistic one, and its lamps light the air in cells of 4 studs. It had no shadows and paler tones before.
669. [x] **The sun sets.** (#114) It fades as it goes below the horizon, and is gone about 25 minutes after. It stayed as bright all night before.
670. [x] **Faster pictures of lit scenes.** (#114) Soft shadows look once for all that could shade a place. Eight pictures of 3058 x 1628 pixels with five lamps take 9 seconds instead of 59.
671. [x] **The shade of lamps in the air.** (#115) It spreads from cell to cell of 4 studs as in Studio, by a law found from about 90 views: in the Soft style on everything, in the Realistic one on beams and particles. Both had plain shadows before.
672. [x] **Chat configurations.** (#115) Every TextChatService holds its window, input bar, bubble and tabs configurations, as Studio gives them, so `TextChatService.ChatInputBarConfiguration` works in a place that never saved one. A new place uses TextChatService, as Studio's templates do.
673. [x] **Service settings scripts may only read.** (#115) `ChatVersion`, `AllowCustomAnimations` and `MaxPlayers` reach clients as the server has them. Clients had the defaults before.
674. [x] **UI styles as Studio works them out.** (#116) 312 of 315 answers match a recording of Studio, 210 did before. Selectors raise its messages, nested rules join their parent's last instance, tokens come from the rule and its own sheet, values are checked and rounded, and changes show on the next frame.
675. [x] **Styles in pictures, layouts and clicks.** (#116) Screenshots show styled colors, text, corners, strokes, gradients and images, the layout takes every styled property and component, and a click finds a styled button where it is drawn. Pictures left styles out before, and the layout took only Size, Position and AnchorPoint.
676. [x] **Signals of the layout.** (#116) `GetPropertyChangedSignal("AbsoluteSize")` and `Changed` fire on clients when AbsoluteSize, AbsolutePosition, AbsoluteRotation, TextBounds, TextFits or a canvas's size changes. Only AbsoluteContentSize fired before.
677. [x] **GUI objects in Folders.** (#116) They are laid out, drawn and clicked as if they were in the object around the Folder. They had no size before.
678. [x] **Style sheets of the server.** (#116) The values, transitions and conditions of StyleRules and StyleQueries reach clients, and clones keep them. A client's copy of a sheet the server made had empty rules before, so its styles did nothing.
679. [x] **Places with characters, tools and accessories in them load.** (#117) A place that has a Humanoid, Tool, Accessory, Hat, Accoutrement or Flag in its Workspace from the start stopped with an error since December 23. A test now loads a place that holds one of every class that can be made, with an NPC that walks and a tool that is picked up.
680. [x] **Scripts run as machine code.** (#117) A place's scripts are compiled to it with Luau's own compiler, read globals and enums once, and call math and the like directly, as in Roblox. A place whose scripts fill terrain with millions of cells runs in half the time. The simulator's own busiest modules do the same.
681. [x] **Large places run faster.** (#117) Changes reach only the parts of the simulator that ask for them, and lone or anchored parts are not grouped again for every read. Of four real places of up to 15,000 instances, one that took over a minute to start takes 3 seconds, and the others take about half as long as before or less.
682. [x] **Bodies that are rebuilt often keep their shape.** (#117) A loose assembly made anew every frame, such as one whose parts change size, gathered rounding errors that doubled each time, and stopped the run after a few seconds.
683. [x] **Wedges in `BasePart:UnionAsync`.** (#117) It, `SubtractAsync` and `IntersectAsync` take WedgeParts and CornerWedgeParts, as those of GeometryService did.
684. [x] **Hover and pressed images.** (#117) ImageButtons show `HoverImage` and `PressedImage` in pictures.
685. [x] **Memory of places built in one step.** (#118) What a script leaves behind is cleared up while it builds, clones or destroys many instances, not only once it waits. A place that builds 168,000 parts, and keeps 16,000, fits in the default heap of 256 MiB. It ran out of memory before.
686. [x] **Models with many parts.** (#118) Putting 16,000 parts into one model takes a third of the time. Each regrouping looked through the whole model once for every part.
687. [x] **Notices that mean something.** (#118) A run reports `approximateLayout` only for layouts of the kinds that can differ from Studio, and `estimatedMass` only for parts whose shape it does not know. Reading any position or center of mass used to raise them.
688. [x] **Long plays of large games.** (#118) Four of five real games, with vehicles, animated bots or effects, play 1.6 to 2.7 times as fast, and one as fast as before. A script's motor speeds, torques and forces, written every frame, no longer make every joint in the world anew, a part with no joints comes and goes without regrouping the world, and an assembly is walked once for all its parts.
689. [x] **What an owner's client turns itself.** (#118) When a client turns a joint of an assembly its player owns, only the assembly's root is sent, and the server's own joints place the rest there. Each part used to land on the server where the client had it.
690. [x] **Property writes.** (#119) Setting a property takes about half the time: only the code that has to do with that property and class runs. Suites that animate many parts every frame finish 17 to 27% sooner.
691. [x] **Large EditableMeshes.** (#119) Adding faces, merging vertices, finding neighbors and working out normals no longer search the whole mesh each time. Building a mesh of 16,200 triangles and taking its picture took 25 seconds and takes under one.
692. [x] **Thousands at once.** (#119) Waiting threads, tags, particle emitters and audio wires no longer cost more each the more there are, and turning a joint in a long chain costs about a third as much: 20,000 `task.delay` calls took 5.5 seconds and take 0.2, and 1,200 wired AudioPlayers took over a minute and take under one second.
693. [x] **Wires that loops kept out.** (#119) A Wire that only a loop, or another between the same pins, kept from connecting connects as soon as that is gone. It used to wait for a later change now and then, by an order that differed from run to run, as did the order of `GetConnectedWires`.

694. [x] **Layout signals.** (#120) AbsolutePosition, AbsoluteSize, AbsoluteContentSize, TextBounds and the rest fire once a frame, between PreRender and PreAnimation, in Studio's order, or at once when a script reads a layout property. Of 70 recorded cases 69 match, up to rounding; 3 did before.
695. [x] **Style rules against Studio.** (#120) Which rule wins, when values reach objects, what transitions do and what selectors answer now follow 220 more cases recorded in Studio, of which 218 match; 133 did before.
696. [x] **Image drawing against Studio.** (#120) EditableImage's circles, lines, rectangles, images and projections blend, round and fade at their edges as in Studio, for every ImageCombineType and ImageAlphaType: all 324 recorded cases match, where 179 differed. Drawing also runs about 80 times as fast.
697. [x] **EditableMesh against Studio.** (#120) IDs with places that are used again, the order of every list, corners, automatic normals, byte colors, bones, FACS poses, batches and hundreds of messages follow 262 recorded cases. 239 match; most of the rest pick another of several equally near elements.
698. [x] **Hit tests of turned and rounded GUI.** (#120) `GetGuiObjectsAtPosition` and the mouse find turned objects where they are drawn, leave out a UICorner's cut corners, count both edges and are not clipped by a turned ancestor, as measured in Studio.
699. [x] **InputObjects that last.** (#121) An InputObject is an Instance: one for the mouse's movement, its wheel, each mouse button and each key, and one for each finger, which change in place and fire Changed, so drag scripts that wait for `input.Changed` to say End work. They were tables without signals.
700. [x] **GUI input against Studio.** (#121) GuiObjects get InputBegan, InputChanged and InputEnded for the mouse, its wheel and fingers, and every event comes in Studio's order with Studio's positions, click counts, GuiState and processed flags. InputSink and Active objects above a button no longer keep presses from it, as they do not in Studio. 102 of 103 recorded cases match.
701. [x] **Gestures from fingers.** (#121) Taps, long presses, pans, pinches, rotations and swipes are recognized from raw touches by thresholds measured in Studio, on GuiObjects and UserInputService: all 90 recorded cases match.
702. [x] **Typing in TextBoxes.** (#121) A click or tap focuses a TextBox with the cursor where it landed, Backspace, Delete, the arrows, Home and End edit it, and CursorPosition, FocusLost's input and TextInput events follow Studio.
703. [x] **Button shades.** (#121) AutoButtonColor draws a button's background at 0.7 of its color under the mouse and 0.3 of the way to white while held, by mouse or finger, and the Roblox button styles light up, as measured in Studio.
704. [x] **Touch scrolling against Studio.** (#122) ScrollingFrames start, lag past their ends and spring back as Studio's do: 119 of 119 recorded drags match. Before, the canvas followed a finger past an end by another curve, and any direction started it.
705. [x] **What a finger that scrolls does to the rest.** (#122) Once a canvas follows a finger, the objects under it hear nothing until the lift, frames that cannot go its way hand it to the one around them, so a row of cards in a page lets the page scroll, and second fingers and fingers from outside do not scroll. 59 of 63 recorded cases match; Studio's own frame timing decides the other four.
706. [x] **The text cursor.** (#122) Screenshots show the cursor, the selection and the scrolled text of a focused TextBox as Studio does (253 of 257 recorded places match), clicks and the arrow keys find their place in long, wrapped and multi-line text (78 of 79 recorded cases), and `MaxVisibleGraphemes` hides characters. Before, no cursor was drawn, a click in more than one line went to the end, and Up and Down did nothing.

707. [x] **Roblox's own interface.** (#123) Screenshots show the top bar, the player list with teams and leaderstats, the tools and the backpack, the health bar and the chat window over the game's own, placed and colored from Studio's pictures. `Core = false` leaves them out. Before, the places they cover looked free.
708. [x] **Text chat against Studio.** (#123) `SendAsync` returns at once, messages are trimmed, escaped, colored, limited in length and to ten in 30 seconds, failures and commands answer with Studio's notices, and `ShouldDeliverCallback` is asked for the sender too: 104 of 105 recorded cases match. Before, `SendAsync` waited for the outcome and any number of messages went through.
709. [x] **What virtual input can't reach.** (#123) VirtualInput refuses places over Roblox's own interface and the keys it keeps, with Studio's errors.
710. [x] **What a capture includes.** (#123) `CaptureScreenshot` keeps the game's interface and leaves Roblox's out, and UICaptureMode All shows both, as in Studio.
711. [x] **Touch controls drawn.** (#124) The dynamic thumbstick's ring, knob and dots, the older thumbstick and the jump button have Studio's places, sizes and fades on a phone and a tablet, held across and upright.
712. [x] **Cameras on screens with cutouts.** (#124) ViewportSize is the area inside the cutouts and the world fills the whole screen, for every projection, ray, field of view, billboard and picture. `headless.guiInsets.Device` takes a table, so upright phones can be described.
713. [x] **What the Mouse meets.** (#124) It looks past the player's own character, reaches 2048 studs, and with nothing there gives a Hit 10,000 studs out, as Studio does. Before, a click through one's own character hit it.
714. [x] **The Mouse follows fingers.** (#124) Touches move `Mouse.X`, `Y`, `Hit` and `GetMouseLocation`, and fire Move, Button1Down and Button1Up.
715. [x] **`Camera:ZoomToExtents` by the screen's width.** (#124) It fits the box across the screen whatever the height, as Studio does.
716. [x] **The smallest move.** (#124) `Humanoid:Move` counts from 0.0032 studs, where it took 0.01 before.
717. [x] **Clicks use tools.** (#125) The left mouse button, a tap on the world and keys bound with `BindActivate` activate the tool in the hand by Studio's rules for interfaces, bound actions, Enabled and ManualActivationOnly.
718. [x] **What click detectors hear.** (#125) Hover stays where the mouse last was outside interfaces, ends out of reach, and is needed for a click; taps enter, click and leave; a held tool silences them; what does not collide and is nearly invisible is looked through.
719. [x] **Actions hear Cancel.** (#125) Unbinding, rebinding and covering an action call it with Cancel, actions can be bound to MouseMovement and Touch, and what a GUI takes reaches neither actions nor the Mouse.
720. [x] **Touch buttons for actions.** (#125) `BindAction` makes Studio's buttons in its seven places, and fingers on them run the action.
721. [x] **Swapping tools quickly.** (#125) A client that equips one tool after another in a frame keeps the last one, and connecting to `Equipped` of a held tool calls the listener at once.
722. [x] **Characters fade in first person.** (#125) The local character's parts fade as the default camera nears, by the rates and rules Studio recorded, and Focus follows a Scriptable camera.
723. [x] **Getting up from seats.** (#125) Destroying a seat or its SeatWeld gets a player's character up, and the server and the client hear each change in Studio's order.
724. [x] **Seats on clients.** (#125) `Seated` and `Died` fire on clients, and a VehicleSeat becomes the camera's subject while the local character sits in it.
725. [x] **Locked mouse.** (#125) LockCenter takes the mouse to the middle of the screen, and a locked mouse's movements come as deltas alone.
726. [x] **What LocalScripts cannot set.** (#125) Player's `Dev…` properties and names and UserGameSettings' members refuse a client's scripts with Studio's messages.

727. [x] **Input actions by Studio's rules.** (#126) How bindings, modifiers, composite directions and contexts combine is now as recorded in 258 cases (`bindings`, `contexts`, `fingers`): the binding that changed last wins, speeds are per second, the wheel, trackpad and pinches move actions, and what a GUI or a bound action took does not reach them. Of the 188 in the first two, 101 matched before.
728. [x] **Render steps recorded.** (#126) 46 cases of BindToRenderStep and RunService's events (`renders`), all of which matched already.
729. [x] **A VirtualInput's odd keys and pointer actions.** (#126) Gamepad, mouse and touch KeyCodes sent as keys come from the keyboard, ButtonSelect is allowed and Thumbstick1 is not, pointer actions of one frame make one event, and the mouse is at -1, -1 until it first moves (`keycodes`, `padkeys`).

730. [x] **Translation by Studio's rules.** (#126) LocalizationTables, Translators and the text of localized interfaces follow 735 recorded cases (`translations`, `dialects`, `templates`, `localized`), all but three: dialects stand in for one another, contexts match by their ending, sources with parameters match whole texts, and numbers and dates are written as each language does. Of the first 292 cases, 97 matched before.

731. [x] **Spawning by Studio's rules.** (#126) 44 recorded cases (`stands`) match: where a character starts on spawns of each size and turn, which spawn it takes by team, colour and RespawnLocation, ForceFields and damage, touched team spawns, and what a respawn takes from the PlayerGui and Backpack. A block that does not collide no longer lifts a character off its spawn.
732. [x] **Touches that start over.** (#126) Touched and TouchEnded follow 224 recorded cases (`bumps`), all but seven: a touch ends and begins again when a part gets its first listener, changes how it collides, or leaves and comes back within a frame, zones touch only what overlaps them, and pinned parts do not touch.
733. [x] **What GetTouchingParts and MoveTo go by.** (#126) `GetTouchingParts` lists parts of the same assembly and what a TouchInterest reaches, `Model:MoveTo` rises only over what the model would collide with, and Glue and ManualGlue hold parts together.

734. [x] **`os.date` in UTC.** (#126) Local dates are UTC and follow the virtual clock, as on a Roblox server, so a run gives the same answers on every machine.

735. [x] **Boxes, pivots and scaling by Studio's rules.** (#128) 285 recorded cases (`scales`) match: which part turns a model's box (the one that covers the most ground), balls and cylinders in boxes, `SetPrimaryPartCFrame` with a moved pivot, the signals of `PivotTo` and `ScaleTo`, and what `ScaleTo` does to 80 classes.
736. [x] **Instances that refuse a parent.** (#128) Animators, Bones, SurfaceAppearances and mesh wraps go only where Studio lets them, with its error, instead of anywhere.
737. [x] **Tags, JSON gaps and query errors.** (#128) 89 recorded cases (`tagging`) match: `CollectionService:GetTags` returned nothing before, tags come sorted, JSON arrays may start with a gap, and `QueryDescendants` takes and refuses the selectors Studio does, with its errors.
738. [x] **The server never counts as loaded.** (#128) `game:IsLoaded()` is false and `game.Loaded` never fires on a server in Studio, so a server script that waits for it waits forever here too. `BindToRenderStep` on the server does nothing instead of raising an error.

739. [x] **Collision groups by ID.** (#128) Part of 191 recorded cases (`masses`, `groups`, `tweens3`): `CollisionGroupId` is 0 until a part enters a world and stays what a script set, an empty name changes nothing, names over 100 characters are refused, and `CanCollideWith` is false for jointed parts and refuses parts of different worlds.
740. [x] **Repeating tweens keep Studio's time.** (#128) What each round runs over is lost, so a tween that repeats every 0.02 seconds takes two frames a round.

741. [x] **Plain casts go by the Default group.** (#128) A cast or overlap query without params passed no groups by before, so `workspace:Raycast` hit parts whose group does not collide with Default. 10 recorded cases (`castgroups`) match.
742. [x] **What Region3 queries see.** (#128) 48 recorded cases (`regions4`, `regions5`) match: `FindPartsInRegion3` and `IsRegion3Empty` go by no collision group, and miss a part made in the same frame until a step, a cast or an overlap query has brought it into the world.

743. [x] **The default player scripts.** (#128) `require(PlayerScripts.PlayerModule)` works in a place without one of its own, with the controls, click-to-move and vehicle controllers Roblox's has, written anew. Recorded cases (`ctrls`, `acts`, `binds`, `clickc`, `seatk`) hold what scripts read from them and which keys and actions they take.
744. [x] **The sounds of a character.** (#128) A LocalScript plays the nine sounds of a character as Studio does while it walks, jumps, falls, climbs, swims, sits and dies: 28 recorded cases (`charsounds`).
745. [x] **What is not archivable stays out of clones.** (#128) A player's character clones to nil, a clone leaves out parts, scripts and interfaces that are not archivable, and references to those keep pointing at the originals. 27 recorded cases (`archives`).
746. [x] **Humanoid states belong to whoever runs the character.** (#128) `SetStateEnabled` on the server does not change what a player's own client does with the character, except for Seated. A character that left a seat is seated again only after it moved off. 34 recorded cases (`simstates`, `reseat`).
747. [x] **Characters and scripts on their own client.** (#128) A character that its client teleports takes its head along, so it can jump there, and lands from high falls as in Studio.
748. [x] **Old names of enum items.** (#128) `Enum.KeyCode.Unknown`, `Enum.Material.Aluminum` and the other old names Studio still takes give today's items, and all 682 enums list Studio's items.
749. [x] **Text sizes on the server.** (#128) An interface in the Workspace measures its text on the server too, and empty text has the height Studio gives it.

750. [x] **What a HumanoidDescription is made of.** (#128) Body parts and accessories are BodyPartDescription and AccessoryDescription children, and the older properties, `SetAccessories` and `GetAccessories` read and write those, with Studio's change signals. Older files open with the children made. 94 recorded cases (`desckids` to `desckids5`).
751. [x] **Dressing a character.** (#128) `ApplyDescription` changes only what differs from the last description, `ApplyDescriptionReset` also takes off what no description put on, and both raise Studio's errors. Scales, colours, clothes and accessories on R6 and R15 follow Studio in the recorded cases (`avat1` to `avat9`).
752. [x] **Building rigs.** (#128) `BuildRigFromAttachments` makes ball sockets with their limits and friction, collision filters and the hip height, and `ReplaceBodyPartR15`, `GetLimb`, `GetAccessories` and `RemoveAccessories` answer as in Studio.
753. [x] **Recordings must answer.** (#128) The replay of Studio's recordings fails when a script gives no answers. Before, three new recordings that waited for a helper script passed without comparing anything, and a difference in a last line was lost.

754. [x] **Whole games in half the time.** (#128) Property reads, grouping of assemblies, layouts, change hooks and path searches do less work for the same answers: two whole games take 41.6 and 34.5 seconds of processor time instead of 84.6 and 57.7, and ten others 38 to 70% fewer instructions.

755. [x] **Where walks end.** (#128) `MoveTo` ends within a stud of its goal or a sixteenth of the root part's speed, falls counted, so jumps along a path arrive as early as in Studio. Characters get through openings of their own width, and a push on one shows in the next frame. 68 measured walks all fit.
756. [x] **Blocks land without passing through each other.** (#128) Boxes that land deep on a side take short steps, so falling stacks come to rest on each other and a dead character's limbs are not flung away, and small parts stay on floors over 1,000 studs wide.
757. [x] **Cars steer as hard as Studio's.** (#128) Cars with hinge motors and steered wheels end a turn of 2.4 seconds 1.41 studs from Studio's on average, where it was 2.86.

758. [x] **Sounds load, play and end as in Studio.** `IsLoaded`, `TimeLength`, `Loaded`, `Played`, `Ended`, looping, playback regions and `PlayLocalSound`, in Studio's order. 121 recorded cases (`sounds`, `soundsb`, `soundsf`).
759. [x] **The log as Studio writes it.** Tables print with their contents, errors and infinite yield warnings are followed by their stack, and `LogService.MessageOut` hears a frame later. Scripts are compiled as Studio plays them, so error levels point at the same lines.
760. [x] **Everyday members and common mistakes.** 621 recorded cases of tools, teams, cameras, text boxes, the task library, the standard libraries at their limits and 280 common script errors; 30 differ, each listed with the reason.

761. [x] **The last missing methods and events.** Skateboards with their riders and controllers, HopperBins, the memory reports of SceneAnalysisService, VideoSampler, `StudioTestService:EndTest` and the rest: every method, event, callback and property of the baseline is there. The few that Roblox has not switched on raise Studio's own error.
762. [x] **The legacy chat.** A place that uses LegacyChatService, or has no TextChatService, gets DefaultChatSystemChatEvents, the Chat modules and ChatServiceRunner, so older games can add speakers, channels and filters. The scripts are written anew; the modules inside ChatMain and chat bubbles are left out.
763. [x] **Badges, products, groups, policies and teleports answer as Studio's.** Argument errors, which side may ask, the order of the checks and what waits, in an unpublished local place: 239 of 272 and 177 of 191 cases of the two largest probes. The rest depends on Roblox's servers.
764. [x] **Team, color and neutrality.** `Player.Team` follows TeamColor and Neutral, with the signals in Studio's order. 28 recorded cases (`sides`).

765. [x] **Whole games side by side.** Games were played in Studio and here with the same steps, and their objects, values and interfaces compared. Out of that: a change to an interface lays out only what it can reach, ground edited and cast at in the same frame, terrain edits that take time on `os.clock`, and scaled, padded, cut and rich text.
766. [x] **A list of what still differs.** [differences.md](differences.md) says what to rely on, what to check in Studio and what needs Roblox's servers.
767. [x] **Loops that watch a clock end.** `while os.clock() - start < x do end` ran forever, since clocks stood still within a frame. Now `os.clock`, `tick`, `elapsedTime`, `DateTime.now` and `GetServerTimeNow` go on as they are read, at the pace measured in Studio, and `--real-clock` counts the time scripts compute.
768. [x] **Wide agents need room to turn between two walls**, as in Studio (`nooks`, `errands`, `hills`, `costs`).
769. [x] **The first frame of a client as Studio's.** Until it has drawn once, a client sees a 1 by 1 viewport, ScreenGuis of 800 by 600 and no top bar inset; then the real sizes arrive with their signals. Scripts in PlayerGui, the Backpack and the character start after that frame. 14 recorded lines, 3 of which differ (`starts`).
770. [x] **Page layouts, hidden and self-sizing scrolling frames, and what lies at a point.** UIPageLayout turns, scrolls and animates by Studio's slots, members with the same LayoutOrder or Name keep their order, and GetGuiObjectsAtPosition agrees in 147 of 150 random cases.
771. [x] **Overlap queries list parts in Studio's order.** GetPartBoundsInBox and the others go through the world in blocks of space, larger parts first and loose ones before anchored, which also decides what MaxParts cuts off. 87 of 88 recorded lines match (`qorder`).
772. [x] **Characters that meet turn each other and slip past**, and push by their weights.
773. [x] **Crates of mesh stack, come to rest and roll.** A mesh or union that lands on a whole face takes short steps as boxes do: stacks of five stand (10 of 10, as in Studio; none did before), tumbled ones come to rest, and round ones roll about as far (`crates`). A mesh's box spans its hulls, and IntersectAsync takes what a part shares with any of several.

## Keeping it current

- `cargo test` runs `tests/parity.rs`, which fails when the coverage below is out of date. After adding or removing an API, run `UPDATE_PARITY=1 cargo test --release --test parity` and commit the updated page.
- To track another class or datatype, add it to `tests/parity/classes.json` or `tests/parity/datatypes.json` with a Luau expression that creates one, then run `python3 tests/parity/refresh.py` and the command above.
- To pick up Roblox API changes, run `python3 tests/parity/refresh.py` again. It reads the API reference pages and rewrites `tests/parity/roblox-api.json`, and `src/members.json`, each tracked member's thread safety and simulation access, which the simulator embeds; `--rules-only` rewrites only the latter. Members that the reference marks as usable but describes as Studio-only go in `tests/parity/excluded.json`.
- To update ReflectionService's data, run `tests/parity/dump_reflection.luau` in Studio as its header says and join the results into `src/reflection.txt`.
- To pick up members Roblox adds to the instance model, run `cargo update -p rbx_reflection_database`, then the full test suite: a property the simulator defined itself stops reaching its getter and setter once the reflection data has it.
- Update the system table by hand when a change alters what a system does.
- Check off a roadmap item, with its pull request, in the change that adds it.

## API coverage

<!-- parity:begin -->
<!-- Generated by tests/parity.rs. Refresh with UPDATE_PARITY=1 cargo test --release --test parity -->

**100% of the methods, events and callbacks** that Roblox gives game scripts are available (1602 of 1602), across all 473 classes that have any. The baseline is every one of the 4079 members in the API dump of Studio 0.751.0.7511598, fetched 2026-12-22. Listed below instead of counted: the 40 [classes closed to game scripts](#classes-closed-to-game-scripts), and the 17 [classes Roblox refuses to hand out](#classes-roblox-refuses-to-hand-out), with 45 members, which the simulator refuses with the same errors.

**100% of the datatype constructors and methods and the Roblox globals** that game scripts can use are available (208 of 208), across all 48 datatypes. Datatype properties are counted separately.

**100% of the deprecated members** of those classes, which older games still use, are available (427 of 427). They are left out of the figures above and below.

| Member kind | Available |
| --- | --- |
| Methods | 1253/1253 (100%) |
| Events | 339/339 (100%) |
| Callbacks | 10/10 (100%) |
| Properties (readable) | 2477/2477 (100%) |
| Datatype constructors and functions | 95/95 (100%) |
| Datatype methods | 102/102 (100%) |
| Datatype properties | 192/192 (100%) |
| Roblox globals | 11/11 (100%) |
| Luau globals and library members | 198/198 (100%) |
| Enum items | 3684/3684 (100%) |

### By area

| Area | Methods | Events and callbacks | Properties (readable) |
| --- | --- | --- | --- |
| Scripts and instances | 136/136 (100%) | 51/51 (100%) | 78/78 (100%) |
| Players and characters | 198/198 (100%) | 59/59 (100%) | 669/669 (100%) |
| World and physics | 137/137 (100%) | 29/29 (100%) | 640/640 (100%) |
| Navigation | 5/5 (100%) | 2/2 (100%) | 7/7 (100%) |
| Networking | 13/13 (100%) | 8/8 (100%) | – |
| Data | 57/57 (100%) | 4/4 (100%) | 17/17 (100%) |
| Tweens and sound | 180/180 (100%) | 44/44 (100%) | 243/243 (100%) |
| Input and UI | 194/194 (100%) | 114/114 (100%) | 687/687 (100%) |
| Platform services | 285/285 (100%) | 32/32 (100%) | 49/49 (100%) |
| Studio and testing | 48/48 (100%) | 6/6 (100%) | 87/87 (100%) |

### By class

<details><summary>Every class</summary>

| Class | Area | Methods | Events and callbacks | Properties (readable) |
| --- | --- | --- | --- | --- |
| Object | Scripts and instances | 2/2 (100%) | 1/1 (100%) | 1/1 (100%) |
| Instance | Scripts and instances | 30/30 (100%) | 8/8 (100%) | 5/5 (100%) |
| ServiceProvider | Scripts and instances | 2/2 (100%) | 3/3 (100%) | – |
| DataModel | Scripts and instances | 2/2 (100%) | 6/6 (100%) | 13/13 (100%) |
| Folder | Scripts and instances | – | – | 2/2 (100%) |
| Model | Scripts and instances | 9/9 (100%) | – | 4/4 (100%) |
| PVInstance | Scripts and instances | 2/2 (100%) | – | – |
| IntValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| StringValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| BoolValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| NumberValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| ObjectValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| BaseScript | Scripts and instances | – | – | 3/3 (100%) |
| CollectionService | Scripts and instances | 10/10 (100%) | 2/2 (100%) | – |
| Debris | Scripts and instances | 1/1 (100%) | – | – |
| RunService | Scripts and instances | 14/14 (100%) | 8/8 (100%) | – |
| Actor | Scripts and instances | 3/3 (100%) | – | – |
| ScriptContext | Scripts and instances | – | 1/1 (100%) | – |
| LogService | Scripts and instances | 9/9 (100%) | 1/1 (100%) | – |
| Logger | Scripts and instances | 6/6 (100%) | 1/1 (100%) | 2/2 (100%) |
| Stats | Scripts and instances | 2/2 (100%) | – | 22/22 (100%) |
| ReplicatedFirst | Scripts and instances | 1/1 (100%) | – | – |
| ContentProvider | Scripts and instances | 10/10 (100%) | 1/1 (100%) | 2/2 (100%) |
| SharedTableRegistry | Scripts and instances | 2/2 (100%) | – | – |
| ConfigService | Scripts and instances | 4/4 (100%) | – | – |
| ConfigSnapshot | Scripts and instances | 3/3 (100%) | 1/1 (100%) | 2/2 (100%) |
| Vector3Value | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| CFrameValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| Color3Value | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| BrickColorValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| RayValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| EncodingService | Scripts and instances | 7/7 (100%) | – | – |
| Players | Players and characters | 16/16 (100%) | 4/4 (100%) | 7/7 (100%) |
| Player | Players and characters | 24/24 (100%) | 7/7 (100%) | 35/35 (100%) |
| Teams | Players and characters | 1/1 (100%) | – | – |
| Team | Players and characters | 1/1 (100%) | 2/2 (100%) | 2/2 (100%) |
| StarterPlayer | Players and characters | – | – | 24/24 (100%) |
| Humanoid | Players and characters | 24/24 (100%) | 18/18 (100%) | 33/33 (100%) |
| HumanoidDescription | Players and characters | 8/8 (100%) | 2/2 (100%) | 40/40 (100%) |
| Animator | Players and characters | 5/5 (100%) | 1/1 (100%) | 4/4 (100%) |
| Animation | Players and characters | – | – | 2/2 (100%) |
| AnimationTrack | Players and characters | 12/12 (100%) | 4/4 (100%) | 9/9 (100%) |
| BackpackItem | Players and characters | – | – | 2/2 (100%) |
| Tool | Players and characters | 2/2 (100%) | 4/4 (100%) | 10/10 (100%) |
| Accoutrement | Players and characters | – | – | 5/5 (100%) |
| Accessory | Players and characters | – | – | 1/1 (100%) |
| JointInstance | Players and characters | – | – | 6/6 (100%) |
| Motor | Players and characters | 1/1 (100%) | – | 3/3 (100%) |
| Motor6D | Players and characters | – | – | 1/1 (100%) |
| Seat | Players and characters | 1/1 (100%) | – | 2/2 (100%) |
| VehicleSeat | Players and characters | 1/1 (100%) | – | 11/11 (100%) |
| SpawnLocation | Players and characters | – | – | 5/5 (100%) |
| AvatarEditorService | Players and characters | 22/22 (100%) | 7/7 (100%) | – |
| ControllerManager | Players and characters | – | – | 9/9 (100%) |
| ControllerBase | Players and characters | – | – | 3/3 (100%) |
| GroundController | Players and characters | – | – | 11/11 (100%) |
| AirController | Players and characters | – | – | 8/8 (100%) |
| ClimbController | Players and characters | – | – | 4/4 (100%) |
| SwimController | Players and characters | – | – | 5/5 (100%) |
| ControllerPartSensor | Players and characters | 1/1 (100%) | – | 8/8 (100%) |
| PlayerScripts | Players and characters | 8/8 (100%) | – | – |
| KeyframeSequenceProvider | Players and characters | 4/4 (100%) | – | – |
| KeyframeSequence | Players and characters | 3/3 (100%) | – | – |
| Keyframe | Players and characters | 6/6 (100%) | – | 1/1 (100%) |
| KeyframeMarker | Players and characters | – | – | 1/1 (100%) |
| PoseBase | Players and characters | – | – | 3/3 (100%) |
| Pose | Players and characters | 3/3 (100%) | – | 1/1 (100%) |
| NumberPose | Players and characters | – | – | 1/1 (100%) |
| IKControl | Players and characters | 6/6 (100%) | – | 11/11 (100%) |
| Bone | Players and characters | – | – | 3/3 (100%) |
| FaceControls | Players and characters | – | – | 50/50 (100%) |
| BodyColors | Players and characters | – | – | 12/12 (100%) |
| Clothing | Players and characters | – | – | 1/1 (100%) |
| Shirt | Players and characters | – | – | 2/2 (100%) |
| Pants | Players and characters | – | – | 2/2 (100%) |
| ShirtGraphic | Players and characters | – | – | 3/3 (100%) |
| CharacterMesh | Players and characters | – | – | 7/7 (100%) |
| WrapLayer | Players and characters | – | – | 12/12 (100%) |
| WrapTarget | Players and characters | 2/2 (100%) | – | – |
| SurfaceAppearance | Players and characters | – | – | 11/11 (100%) |
| BodyPartDescription | Players and characters | – | – | 5/5 (100%) |
| AccessoryDescription | Players and characters | 1/1 (100%) | – | 8/8 (100%) |
| AnimationConstraint | Players and characters | – | – | 8/8 (100%) |
| ForceField | Players and characters | – | – | 1/1 (100%) |
| BuoyancySensor | Players and characters | – | – | 2/2 (100%) |
| Dialog | Players and characters | 1/1 (100%) | 1/1 (100%) | 10/10 (100%) |
| DialogChoice | Players and characters | – | – | 4/4 (100%) |
| AvatarCreationService | Players and characters | 13/13 (100%) | 3/3 (100%) | – |
| Workspace | World and physics | 7/7 (100%) | 1/1 (100%) | 14/14 (100%) |
| WorldRoot | World and physics | 17/17 (100%) | – | – |
| BasePart | World and physics | 24/24 (100%) | 2/2 (100%) | 44/44 (100%) |
| Part | World and physics | – | – | 1/1 (100%) |
| MeshPart | World and physics | 2/2 (100%) | – | 7/7 (100%) |
| Attachment | World and physics | 1/1 (100%) | – | 11/11 (100%) |
| WeldConstraint | World and physics | – | – | 4/4 (100%) |
| Terrain | World and physics | 29/29 (100%) | – | 8/8 (100%) |
| Camera | World and physics | 9/9 (100%) | 1/1 (100%) | 17/17 (100%) |
| Explosion | World and physics | – | 1/1 (100%) | 8/8 (100%) |
| PhysicsService | World and physics | 8/8 (100%) | – | – |
| Lighting | World and physics | 5/5 (100%) | 1/1 (100%) | 20/20 (100%) |
| Constraint | World and physics | – | – | 6/6 (100%) |
| HingeConstraint | World and physics | – | – | 14/14 (100%) |
| SpringConstraint | World and physics | – | – | 11/11 (100%) |
| RopeConstraint | World and physics | – | – | 9/9 (100%) |
| RodConstraint | World and physics | – | – | 6/6 (100%) |
| SlidingBallConstraint | World and physics | – | – | 14/14 (100%) |
| CylindricalConstraint | World and physics | – | – | 16/16 (100%) |
| BallSocketConstraint | World and physics | – | – | 8/8 (100%) |
| AlignPosition | World and physics | – | – | 11/11 (100%) |
| AlignOrientation | World and physics | – | – | 12/12 (100%) |
| LinearVelocity | World and physics | – | – | 14/14 (100%) |
| AngularVelocity | World and physics | – | – | 4/4 (100%) |
| VectorForce | World and physics | – | – | 3/3 (100%) |
| Torque | World and physics | – | – | 2/2 (100%) |
| NoCollisionConstraint | World and physics | – | – | 3/3 (100%) |
| ParticleEmitter | World and physics | 2/2 (100%) | – | 57/57 (100%) |
| TrussPart | World and physics | – | – | 1/1 (100%) |
| PartOperation | World and physics | 1/1 (100%) | – | 4/4 (100%) |
| TorsionSpringConstraint | World and physics | – | – | 9/9 (100%) |
| UniversalConstraint | World and physics | – | – | 4/4 (100%) |
| LineForce | World and physics | – | – | 5/5 (100%) |
| WorldModel | World and physics | – | – | 1/1 (100%) |
| DragDetector | World and physics | 5/5 (100%) | 3/3 (100%) | 27/27 (100%) |
| Highlight | World and physics | – | – | 7/7 (100%) |
| SelectionBox | World and physics | – | – | 3/3 (100%) |
| HandleAdornment | World and physics | – | 4/4 (100%) | 5/5 (100%) |
| BoxHandleAdornment | World and physics | – | – | 3/3 (100%) |
| ConeHandleAdornment | World and physics | – | – | 5/5 (100%) |
| PyramidHandleAdornment | World and physics | – | – | 5/5 (100%) |
| CylinderHandleAdornment | World and physics | – | – | 6/6 (100%) |
| LineHandleAdornment | World and physics | – | – | 2/2 (100%) |
| SphereHandleAdornment | World and physics | – | – | 3/3 (100%) |
| ImageHandleAdornment | World and physics | – | – | 4/4 (100%) |
| Handles | World and physics | – | 5/5 (100%) | 2/2 (100%) |
| ArcHandles | World and physics | – | 5/5 (100%) | 1/1 (100%) |
| Beam | World and physics | 1/1 (100%) | – | 21/21 (100%) |
| Trail | World and physics | 1/1 (100%) | – | 18/18 (100%) |
| Fire | World and physics | – | – | 7/7 (100%) |
| Smoke | World and physics | – | – | 7/7 (100%) |
| Sparkles | World and physics | – | – | 5/5 (100%) |
| Decal | World and physics | – | – | 19/19 (100%) |
| Texture | World and physics | – | – | 4/4 (100%) |
| DataModelMesh | World and physics | – | – | 3/3 (100%) |
| FileMesh | World and physics | – | – | 4/4 (100%) |
| SpecialMesh | World and physics | – | – | 1/1 (100%) |
| Light | World and physics | – | – | 4/4 (100%) |
| PointLight | World and physics | – | – | 1/1 (100%) |
| SpotLight | World and physics | – | – | 3/3 (100%) |
| SurfaceLight | World and physics | – | – | 3/3 (100%) |
| Atmosphere | World and physics | – | – | 7/7 (100%) |
| Sky | World and physics | – | – | 21/21 (100%) |
| Clouds | World and physics | – | – | 4/4 (100%) |
| PostEffect | World and physics | – | – | 1/1 (100%) |
| BloomEffect | World and physics | – | – | 3/3 (100%) |
| BlurEffect | World and physics | – | – | 1/1 (100%) |
| ColorCorrectionEffect | World and physics | – | – | 6/6 (100%) |
| DepthOfFieldEffect | World and physics | – | – | 4/4 (100%) |
| SunRaysEffect | World and physics | – | – | 2/2 (100%) |
| MaterialService | World and physics | 3/3 (100%) | – | – |
| MaterialVariant | World and physics | – | – | 7/7 (100%) |
| PlayerViewService | World and physics | 1/1 (100%) | – | – |
| PathfindingService | Navigation | 2/2 (100%) | – | – |
| Path | Navigation | 3/3 (100%) | 2/2 (100%) | 1/1 (100%) |
| PathfindingModifier | Navigation | – | – | 2/2 (100%) |
| PathfindingLink | Navigation | – | – | 4/4 (100%) |
| RemoteEvent | Networking | 3/3 (100%) | 2/2 (100%) | – |
| UnreliableRemoteEvent | Networking | 3/3 (100%) | 2/2 (100%) | – |
| RemoteFunction | Networking | 2/2 (100%) | 2/2 (100%) | – |
| BindableEvent | Networking | 1/1 (100%) | 1/1 (100%) | – |
| BindableFunction | Networking | 1/1 (100%) | 1/1 (100%) | – |
| MessagingService | Networking | 2/2 (100%) | – | – |
| DataStoreService | Data | 6/6 (100%) | – | – |
| GlobalDataStore | Data | 6/6 (100%) | – | – |
| DataStore | Data | 4/4 (100%) | – | – |
| OrderedDataStore | Data | 1/1 (100%) | – | – |
| Pages | Data | 2/2 (100%) | – | 1/1 (100%) |
| DataStoreOptions | Data | 1/1 (100%) | – | 1/1 (100%) |
| MemoryStoreService | Data | 4/4 (100%) | – | – |
| HttpService | Data | 9/9 (100%) | – | 1/1 (100%) |
| WebStreamClient | Data | 2/2 (100%) | 4/4 (100%) | 1/1 (100%) |
| MemoryStoreSortedMap | Data | 6/6 (100%) | – | – |
| MemoryStoreQueue | Data | 4/4 (100%) | – | – |
| MemoryStoreHashMap | Data | 5/5 (100%) | – | – |
| DataStoreSetOptions | Data | 2/2 (100%) | – | – |
| DataStoreGetOptions | Data | – | – | 1/1 (100%) |
| DataStoreIncrementOptions | Data | 2/2 (100%) | – | – |
| DataStoreKeyInfo | Data | 2/2 (100%) | – | 3/3 (100%) |
| DataStoreInfo | Data | – | – | 3/3 (100%) |
| DataStoreListingPages | Data | – | – | 1/1 (100%) |
| DataStoreKeyPages | Data | – | – | 1/1 (100%) |
| DataStoreKey | Data | – | – | 1/1 (100%) |
| DataStoreObjectVersionInfo | Data | – | – | 3/3 (100%) |
| TweenService | Tweens and sound | 3/3 (100%) | – | – |
| TweenBase | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 1/1 (100%) |
| Tween | Tweens and sound | – | – | 2/2 (100%) |
| SoundService | Tweens and sound | 4/4 (100%) | – | 13/13 (100%) |
| Sound | Tweens and sound | 4/4 (100%) | 7/7 (100%) | 21/21 (100%) |
| AudioPlayer | Tweens and sound | 7/7 (100%) | 3/3 (100%) | 13/13 (100%) |
| AudioEmitter | Tweens and sound | 10/10 (100%) | 1/1 (100%) | 9/9 (100%) |
| AudioListener | Tweens and sound | 10/10 (100%) | 1/1 (100%) | 7/7 (100%) |
| AudioDeviceInput | Tweens and sound | 5/5 (100%) | 1/1 (100%) | 5/5 (100%) |
| AudioDeviceOutput | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 1/1 (100%) |
| Wire | Tweens and sound | – | – | 5/5 (100%) |
| SoundGroup | Tweens and sound | – | – | 1/1 (100%) |
| SoundEffect | Tweens and sound | – | – | 2/2 (100%) |
| ChorusSoundEffect | Tweens and sound | – | – | 3/3 (100%) |
| CompressorSoundEffect | Tweens and sound | – | – | 6/6 (100%) |
| DistortionSoundEffect | Tweens and sound | – | – | 1/1 (100%) |
| EchoSoundEffect | Tweens and sound | – | – | 4/4 (100%) |
| EqualizerSoundEffect | Tweens and sound | – | – | 3/3 (100%) |
| FlangeSoundEffect | Tweens and sound | – | – | 3/3 (100%) |
| PitchShiftSoundEffect | Tweens and sound | – | – | 1/1 (100%) |
| ReverbSoundEffect | Tweens and sound | – | – | 5/5 (100%) |
| TremoloSoundEffect | Tweens and sound | – | – | 3/3 (100%) |
| AudioAnalyzer | Tweens and sound | 4/4 (100%) | 1/1 (100%) | 4/4 (100%) |
| AudioChorus | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 4/4 (100%) |
| AudioCompressor | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 6/6 (100%) |
| AudioDistortion | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 2/2 (100%) |
| AudioEcho | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 6/6 (100%) |
| AudioEqualizer | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 5/5 (100%) |
| AudioFader | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 2/2 (100%) |
| AudioFilter | Tweens and sound | 4/4 (100%) | 1/1 (100%) | 5/5 (100%) |
| AudioFlanger | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 4/4 (100%) |
| AudioGate | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 4/4 (100%) |
| AudioLimiter | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 3/3 (100%) |
| AudioPitchShifter | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 3/3 (100%) |
| AudioReverb | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 13/13 (100%) |
| AudioTremolo | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 7/7 (100%) |
| AudioRecorder | Tweens and sound | 9/9 (100%) | 1/1 (100%) | 3/3 (100%) |
| AudioTextToSpeech | Tweens and sound | 8/8 (100%) | 3/3 (100%) | 12/12 (100%) |
| AudioSpeechToText | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 3/3 (100%) |
| AudioSearchParams | Tweens and sound | – | – | 10/10 (100%) |
| UserInputService | Input and UI | 24/24 (100%) | 26/26 (100%) | 16/16 (100%) |
| VirtualInput | Input and UI | 7/7 (100%) | – | 1/1 (100%) |
| ContextActionService | Input and UI | 14/14 (100%) | 2/2 (100%) | – |
| GuiService | Input and UI | 15/15 (100%) | 2/2 (100%) | 11/11 (100%) |
| ProximityPromptService | Input and UI | – | 8/8 (100%) | 3/3 (100%) |
| ProximityPrompt | Input and UI | 2/2 (100%) | 8/8 (100%) | 16/16 (100%) |
| ClickDetector | Input and UI | – | 4/4 (100%) | 3/3 (100%) |
| StarterGui | Input and UI | 4/4 (100%) | – | 2/2 (100%) |
| BasePlayerGui | Input and UI | 1/1 (100%) | – | – |
| PlayerGui | Input and UI | – | – | 3/3 (100%) |
| LayerCollector | Input and UI | 1/1 (100%) | – | 3/3 (100%) |
| ScreenGui | Input and UI | – | – | 5/5 (100%) |
| GuiBase2d | Input and UI | – | 1/1 (100%) | 10/10 (100%) |
| GuiObject | Input and UI | – | 16/16 (100%) | 26/26 (100%) |
| Frame | Input and UI | – | – | 1/1 (100%) |
| GuiButton | Input and UI | – | 8/8 (100%) | 6/6 (100%) |
| TextButton | Input and UI | – | – | 23/23 (100%) |
| TextLabel | Input and UI | – | – | 23/23 (100%) |
| TextBox | Input and UI | 3/3 (100%) | 3/3 (100%) | 30/30 (100%) |
| ImageLabel | Input and UI | – | – | 12/12 (100%) |
| ImageButton | Input and UI | – | – | 16/16 (100%) |
| TextService | Input and UI | 6/6 (100%) | – | – |
| LocalizationService | Input and UI | 5/5 (100%) | – | 2/2 (100%) |
| StyleBase | Input and UI | 3/3 (100%) | 1/1 (100%) | – |
| StyleRule | Input and UI | 9/9 (100%) | – | 3/3 (100%) |
| StyleSheet | Input and UI | 2/2 (100%) | – | – |
| StyleLink | Input and UI | – | – | 1/1 (100%) |
| StyleDerive | Input and UI | – | – | 2/2 (100%) |
| ScrollingFrame | Input and UI | 2/2 (100%) | – | 20/20 (100%) |
| UIGridStyleLayout | Input and UI | – | – | 5/5 (100%) |
| UIListLayout | Input and UI | – | – | 5/5 (100%) |
| UIGridLayout | Input and UI | – | – | 6/6 (100%) |
| UIPageLayout | Input and UI | 4/4 (100%) | 3/3 (100%) | 10/10 (100%) |
| BillboardGui | Input and UI | – | – | 16/16 (100%) |
| SurfaceGuiBase | Input and UI | – | – | 3/3 (100%) |
| SurfaceGui | Input and UI | – | – | 10/10 (100%) |
| InputContext | Input and UI | – | – | 3/3 (100%) |
| InputAction | Input and UI | 1/1 (100%) | 3/3 (100%) | 4/4 (100%) |
| InputBinding | Input and UI | 2/2 (100%) | – | 23/23 (100%) |
| HapticService | Input and UI | 4/4 (100%) | – | – |
| UserGameSettings | Input and UI | 7/7 (100%) | 2/2 (100%) | 13/13 (100%) |
| LocalizationTable | Input and UI | 11/11 (100%) | – | 1/1 (100%) |
| TextFilterResult | Input and UI | 2/2 (100%) | – | – |
| ViewportFrame | Input and UI | – | – | 6/6 (100%) |
| CanvasGroup | Input and UI | – | – | 2/2 (100%) |
| VideoFrame | Input and UI | 2/2 (100%) | 6/6 (100%) | 12/12 (100%) |
| UICorner | Input and UI | – | – | 5/5 (100%) |
| UIGradient | Input and UI | – | – | 8/8 (100%) |
| UIStroke | Input and UI | – | – | 10/10 (100%) |
| UIPadding | Input and UI | – | – | 4/4 (100%) |
| UIScale | Input and UI | – | – | 1/1 (100%) |
| UIAspectRatioConstraint | Input and UI | – | – | 3/3 (100%) |
| UISizeConstraint | Input and UI | – | – | 2/2 (100%) |
| UITextSizeConstraint | Input and UI | – | – | 2/2 (100%) |
| UIFlexItem | Input and UI | – | – | 4/4 (100%) |
| UITableLayout | Input and UI | – | – | 4/4 (100%) |
| UIDragDetector | Input and UI | 4/4 (100%) | 3/3 (100%) | 23/23 (100%) |
| Path2D | Input and UI | 13/13 (100%) | 1/1 (100%) | 5/5 (100%) |
| StyleQuery | Input and UI | 4/4 (100%) | – | 1/1 (100%) |
| VRService | Input and UI | 6/6 (100%) | 4/4 (100%) | 8/8 (100%) |
| BubbleChatConfiguration | Input and UI | – | – | 16/16 (100%) |
| ChatWindowConfiguration | Input and UI | 1/1 (100%) | – | 15/15 (100%) |
| ChatInputBarConfiguration | Input and UI | – | – | 16/16 (100%) |
| ChannelTabsConfiguration | Input and UI | – | – | 12/12 (100%) |
| TextChatCommand | Input and UI | – | 1/1 (100%) | 6/6 (100%) |
| TextChatMessage | Input and UI | – | – | 11/11 (100%) |
| TextChatMessageProperties | Input and UI | – | – | 3/3 (100%) |
| BubbleChatMessageProperties | Input and UI | – | – | 6/6 (100%) |
| MarketplaceService | Platform services | 27/27 (100%) | 9/9 (100%) | – |
| TeleportService | Platform services | 9/9 (100%) | 2/2 (100%) | – |
| BadgeService | Platform services | 4/4 (100%) | – | – |
| PolicyService | Platform services | 2/2 (100%) | – | – |
| GroupService | Platform services | 6/6 (100%) | – | – |
| SocialService | Platform services | 13/13 (100%) | 2/2 (100%) | – |
| AnalyticsService | Platform services | 10/10 (100%) | – | – |
| InsertService | Platform services | 6/6 (100%) | – | – |
| AssetService | Platform services | 25/25 (100%) | – | – |
| EditableImage | Platform services | 10/10 (100%) | – | 1/1 (100%) |
| EditableMesh | Platform services | 93/93 (100%) | – | 1/1 (100%) |
| TextChatService | Platform services | 5/5 (100%) | 6/6 (100%) | 4/4 (100%) |
| Chat | Platform services | 8/8 (100%) | 1/1 (100%) | 2/2 (100%) |
| TextChannel | Platform services | 4/4 (100%) | 3/3 (100%) | 2/2 (100%) |
| TextSource | Platform services | – | – | 2/2 (100%) |
| ExperienceNotificationService | Platform services | 2/2 (100%) | 1/1 (100%) | – |
| VoiceChatService | Platform services | 2/2 (100%) | – | – |
| AdService | Platform services | 8/8 (100%) | – | – |
| UserService | Platform services | 2/2 (100%) | – | – |
| TeleportOptions | Platform services | 2/2 (100%) | – | 4/4 (100%) |
| ExperienceInviteOptions | Platform services | – | – | 4/4 (100%) |
| Translator | Platform services | 2/2 (100%) | – | 1/1 (100%) |
| CaptureService | Platform services | 11/11 (100%) | 3/3 (100%) | – |
| CommerceService | Platform services | 4/4 (100%) | 1/1 (100%) | – |
| GeometryService | World and physics | 9/9 (100%) | – | – |
| GenerationService | Platform services | 3/3 (100%) | – | – |
| TextGenerator | Platform services | 1/1 (100%) | – | 4/4 (100%) |
| BodyVelocity | World and physics | 2/2 (100%) | – | 3/3 (100%) |
| BodyPosition | World and physics | 1/1 (100%) | 1/1 (100%) | 4/4 (100%) |
| BodyGyro | World and physics | – | – | 4/4 (100%) |
| BodyForce | World and physics | – | – | 1/1 (100%) |
| BodyThrust | World and physics | – | – | 2/2 (100%) |
| BodyAngularVelocity | World and physics | – | – | 3/3 (100%) |
| RocketPropulsion | World and physics | 2/2 (100%) | 1/1 (100%) | 11/11 (100%) |
| Glue | World and physics | – | – | 4/4 (100%) |
| VelocityMotor | World and physics | – | – | 4/4 (100%) |
| AtmosphereSensor | World and physics | – | – | 2/2 (100%) |
| FluidForceSensor | World and physics | 1/1 (100%) | – | 5/5 (100%) |
| TerrainDetail | World and physics | – | – | 5/5 (100%) |
| SkateboardPlatform | World and physics | 1/1 (100%) | 3/3 (100%) | 5/5 (100%) |
| SensorBase | World and physics | – | 1/1 (100%) | 1/1 (100%) |
| TerrainRegion | World and physics | – | – | 1/1 (100%) |
| TriangleMeshPart | World and physics | – | – | 4/4 (100%) |
| DynamicRotate | World and physics | – | – | 1/1 (100%) |
| IntConstrainedValue | Scripts and instances | – | 1/1 (100%) | 4/4 (100%) |
| DoubleConstrainedValue | Scripts and instances | – | 1/1 (100%) | 4/4 (100%) |
| BinaryStringValue | Scripts and instances | – | 1/1 (100%) | – |
| ProceduralModel | Scripts and instances | 2/2 (100%) | – | 3/3 (100%) |
| GeneratedFolder | Scripts and instances | 1/1 (100%) | – | – |
| CustomEvent | Scripts and instances | 2/2 (100%) | 2/2 (100%) | – |
| CustomEventReceiver | Scripts and instances | 1/1 (100%) | 3/3 (100%) | 1/1 (100%) |
| ReflectionService | Scripts and instances | 5/5 (100%) | – | – |
| SerializationService | Scripts and instances | 2/2 (100%) | – | – |
| UserSettings | Scripts and instances | 2/2 (100%) | – | – |
| AvatarAccessoryRules | Players and characters | – | – | 15/15 (100%) |
| AvatarAnimationRules | Players and characters | – | – | 18/18 (100%) |
| AvatarBodyRules | Players and characters | – | – | 15/15 (100%) |
| AvatarClothingRules | Players and characters | – | – | 14/14 (100%) |
| AvatarCollisionRules | Players and characters | – | – | 5/5 (100%) |
| MakeupDescription | Players and characters | 1/1 (100%) | – | 4/4 (100%) |
| HumanoidRigDescription | Players and characters | 4/4 (100%) | – | 110/110 (100%) |
| DigitsRigDescription | Players and characters | 4/4 (100%) | – | 41/41 (100%) |
| AnimationPlayer | Players and characters | 5/5 (100%) | 2/2 (100%) | 7/7 (100%) |
| AnimationNodeDefinition | Players and characters | 4/4 (100%) | 1/1 (100%) | 2/2 (100%) |
| AnimationValueNodeDefinition | Players and characters | – | – | 2/2 (100%) |
| WrapDeformer | Players and characters | 3/3 (100%) | – | – |
| WrapTextureTransfer | Players and characters | 1/1 (100%) | – | 3/3 (100%) |
| Skin | Players and characters | – | – | 1/1 (100%) |
| HopperBin | Players and characters | – | 2/2 (100%) | 2/2 (100%) |
| Flag | Players and characters | – | – | 1/1 (100%) |
| FlagStand | Players and characters | – | 1/1 (100%) | 1/1 (100%) |
| AnimationClipProvider | Players and characters | 10/10 (100%) | – | – |
| BaseWrap | Players and characters | – | – | 6/6 (100%) |
| AnimationClip | Players and characters | – | – | 3/3 (100%) |
| FloatCurve | Tweens and sound | 7/7 (100%) | – | 1/1 (100%) |
| RotationCurve | Tweens and sound | 7/7 (100%) | – | 1/1 (100%) |
| Vector3Curve | Tweens and sound | 4/4 (100%) | – | – |
| EulerRotationCurve | Tweens and sound | 5/5 (100%) | – | 1/1 (100%) |
| MarkerCurve | Tweens and sound | 4/4 (100%) | – | 1/1 (100%) |
| ValueCurve | Tweens and sound | 8/8 (100%) | – | 2/2 (100%) |
| CompositeValueCurve | Tweens and sound | 2/2 (100%) | – | 1/1 (100%) |
| AudioChannelMixer | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 1/1 (100%) |
| AudioChannelSplitter | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 1/1 (100%) |
| AudioStreamReader | Tweens and sound | 5/5 (100%) | 1/1 (100%) | 4/4 (100%) |
| AudioStreamWriter | Tweens and sound | 5/5 (100%) | 1/1 (100%) | 4/4 (100%) |
| VideoPlayer | Tweens and sound | 7/7 (100%) | 4/4 (100%) | 9/9 (100%) |
| VideoDisplay | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 7/7 (100%) |
| VideoService | Tweens and sound | 1/1 (100%) | – | – |
| HapticEffect | Input and UI | 4/4 (100%) | 1/1 (100%) | 4/4 (100%) |
| InputActionLabel | Input and UI | – | – | 12/12 (100%) |
| SkateboardController | Input and UI | – | 1/1 (100%) | 2/2 (100%) |
| UIBlur | Input and UI | – | – | 4/4 (100%) |
| UIShadow | Input and UI | – | – | 10/10 (100%) |
| ParticleEmitter2D | Input and UI | 2/2 (100%) | – | 50/50 (100%) |
| GetTextBoundsParams | Input and UI | – | – | 5/5 (100%) |
| SelectionSphere | Input and UI | – | – | 2/2 (100%) |
| SurfaceSelection | Input and UI | – | – | 1/1 (100%) |
| SelectionPartLasso | Input and UI | – | – | 1/1 (100%) |
| SelectionPointLasso | Input and UI | – | – | 1/1 (100%) |
| FloorWire | Input and UI | – | – | 8/8 (100%) |
| WireframeHandleAdornment | Input and UI | 5/5 (100%) | – | 2/2 (100%) |
| ColorGradingEffect | Input and UI | – | – | 1/1 (100%) |
| Message | Input and UI | – | – | 1/1 (100%) |
| AdGui | Input and UI | – | – | 5/5 (100%) |
| GamepadService | Input and UI | 2/2 (100%) | – | 1/1 (100%) |
| GuiBase3d | Input and UI | – | – | 3/3 (100%) |
| PVAdornment | Input and UI | – | – | 1/1 (100%) |
| PartAdornment | Input and UI | – | – | 1/1 (100%) |
| InstanceAdornment | Input and UI | – | – | 1/1 (100%) |
| SelectionLasso | Input and UI | – | – | 1/1 (100%) |
| FaceInstance | Input and UI | – | – | 1/1 (100%) |
| Feature | Input and UI | – | – | 4/4 (100%) |
| TextChannelWindow | Input and UI | – | – | 4/4 (100%) |
| ChatWindowMessageProperties | Input and UI | – | – | 6/6 (100%) |
| MatchmakingService | Platform services | 3/3 (100%) | – | – |
| RecommendationService | Platform services | 8/8 (100%) | – | – |
| ModerationService | Platform services | 5/5 (100%) | – | – |
| IntegrityService | Platform services | – | 1/1 (100%) | – |
| MLService | Platform services | 1/1 (100%) | – | – |
| AdPortal | Platform services | – | – | 1/1 (100%) |
| Mouse | Input and UI | – | 8/8 (100%) | 12/12 (100%) |
| Controller | Input and UI | 3/3 (100%) | 1/1 (100%) | – |
| ControlState | Input and UI | 14/14 (100%) | 1/1 (100%) | 1/1 (100%) |
| Dragger | Input and UI | 4/4 (100%) | – | – |
| StarterGear | Players and characters | – | – | 1/1 (100%) |
| PlayerRole | Players and characters | – | – | 3/3 (100%) |
| AvatarEffectDescription | Players and characters | – | – | 2/2 (100%) |
| StateMachineTransitionDefinition | Players and characters | – | – | 4/4 (100%) |
| PhysicsActivitySensor | World and physics | – | – | 3/3 (100%) |
| JointsService | World and physics | 5/5 (100%) | – | – |
| AudioWindSynthesizer | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 5/5 (100%) |
| AdPlacement | Platform services | – | – | 7/7 (100%) |
| FeatureMatchingTable | Platform services | 1/1 (100%) | – | 1/1 (100%) |
| CoreGuiConfiguration | Input and UI | – | – | 3/3 (100%) |
| CapturesViewConfiguration | Input and UI | – | – | 1/1 (100%) |
| PlayerListConfiguration | Input and UI | – | – | 1/1 (100%) |
| SelfViewConfiguration | Input and UI | – | – | 1/1 (100%) |
| BaseCoreGuiConfiguration | Input and UI | – | – | 1/1 (100%) |
| ScreenshotHud | Input and UI | – | – | 8/8 (100%) |
| AuthService | Platform services | 2/2 (100%) | – | – |
| FeatureMatchingService | Platform services | 1/1 (100%) | – | – |
| NotificationService | Platform services | – | 2/2 (100%) | – |
| PointsService | Platform services | – | 1/1 (100%) | – |
| AssetDeliveryProxy | Platform services | – | – | 3/3 (100%) |
| HttpRbxApiService | Platform services | 1/1 (100%) | – | – |
| VoiceChatInternal | Platform services | 1/1 (100%) | – | – |
| QueueService | Data | 1/1 (100%) | – | – |
| ScriptService | Scripts and instances | 1/1 (100%) | – | – |
| UniqueIdLookupService | Scripts and instances | 1/1 (100%) | – | – |
| TestService | Studio and testing | 15/15 (100%) | 3/3 (100%) | 13/13 (100%) |
| StudioTestService | Studio and testing | 5/5 (100%) | – | – |
| SceneAnalysisService | Studio and testing | 7/7 (100%) | – | – |
| MicroProfilerService | Studio and testing | 3/3 (100%) | 1/1 (100%) | – |
| Selection | Studio and testing | – | 1/1 (100%) | 1/1 (100%) |
| IncrementalPatchBuilder | Studio and testing | – | – | 6/6 (100%) |
| FunctionalTest | Studio and testing | 5/5 (100%) | – | 1/1 (100%) |
| RenderingTest | Studio and testing | 1/1 (100%) | 1/1 (100%) | 15/15 (100%) |
| ReflectionMetadataClass | Studio and testing | – | – | 4/4 (100%) |
| ReflectionMetadataItem | Studio and testing | – | – | 16/16 (100%) |
| Capture | Platform services | – | – | 5/5 (100%) |
| InputObject | Input and UI | 1/1 (100%) | – | 5/5 (100%) |
| NetworkReplicator | Networking | 1/1 (100%) | – | – |
| PackageLink | Studio and testing | – | – | 5/5 (100%) |
| TeleportAsyncResult | Platform services | – | – | 2/2 (100%) |
| TestCase | Studio and testing | 3/3 (100%) | – | 4/4 (100%) |
| TestExecutionContext | Studio and testing | 1/1 (100%) | – | – |
| TestFailure | Studio and testing | 3/3 (100%) | – | 4/4 (100%) |
| TestResult | Studio and testing | 2/2 (100%) | – | 9/9 (100%) |
| TestRunResult | Studio and testing | 1/1 (100%) | – | 7/7 (100%) |
| TestSuite | Studio and testing | 2/2 (100%) | – | 2/2 (100%) |
| TextFilterTranslatedResult | Platform services | 2/2 (100%) | – | 2/2 (100%) |
| VideoCapture | Platform services | – | – | 1/1 (100%) |
| VideoSampler | Platform services | 1/1 (100%) | – | 2/2 (100%) |

</details>

### By datatype

<details><summary>Every datatype</summary>

| Datatype | Area | Constructors and functions | Methods | Properties |
| --- | --- | --- | --- | --- |
| Axes | World and physics | 1/1 (100%) | – | 9/9 (100%) |
| BrickColor | World and physics | 13/13 (100%) | – | 8/8 (100%) |
| CFrame | World and physics | 11/11 (100%) | 31/31 (100%) | 18/18 (100%) |
| CatalogSearchParams | Platform services | 1/1 (100%) | – | 14/14 (100%) |
| Collection | Scripts and instances | – | 3/3 (100%) | 3/3 (100%) |
| Color3 | Input and UI | 5/5 (100%) | 7/7 (100%) | 6/6 (100%) |
| ColorSequence | Input and UI | 1/1 (100%) | – | 1/1 (100%) |
| ColorSequenceKeypoint | Input and UI | 1/1 (100%) | – | 2/2 (100%) |
| Content | Scripts and instances | 3/3 (100%) | – | 3/3 (100%) |
| DateTime | Scripts and instances | 6/6 (100%) | 5/5 (100%) | 2/2 (100%) |
| Enum | Scripts and instances | – | 3/3 (100%) | – |
| EnumItem | Scripts and instances | – | – | 3/3 (100%) |
| Enums | Scripts and instances | – | 1/1 (100%) | – |
| Faces | World and physics | 1/1 (100%) | – | 6/6 (100%) |
| FloatCurveKey | Tweens and sound | 1/1 (100%) | – | 5/5 (100%) |
| Font | Input and UI | 4/4 (100%) | – | 4/4 (100%) |
| Instance | Scripts and instances | 2/2 (100%) | – | – |
| NumberRange | Tweens and sound | 1/1 (100%) | – | 2/2 (100%) |
| NumberSequence | Tweens and sound | 1/1 (100%) | – | 1/1 (100%) |
| NumberSequenceKeypoint | Tweens and sound | 1/1 (100%) | – | 3/3 (100%) |
| OverlapParams | World and physics | 1/1 (100%) | 1/1 (100%) | 9/9 (100%) |
| Path2DControlPoint | Input and UI | 1/1 (100%) | – | 3/3 (100%) |
| PathWaypoint | Navigation | 1/1 (100%) | – | 3/3 (100%) |
| PhysicalProperties | World and physics | 1/1 (100%) | – | 6/6 (100%) |
| RBXScriptConnection | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| RBXScriptSignal | Scripts and instances | – | 4/4 (100%) | – |
| Random | Scripts and instances | 1/1 (100%) | 5/5 (100%) | – |
| Ray | World and physics | 1/1 (100%) | 2/2 (100%) | 4/4 (100%) |
| RaycastParams | World and physics | 1/1 (100%) | 1/1 (100%) | 10/10 (100%) |
| RaycastResult | World and physics | – | – | 5/5 (100%) |
| Rect | Input and UI | 1/1 (100%) | – | 4/4 (100%) |
| Region3 | World and physics | 1/1 (100%) | 1/1 (100%) | 2/2 (100%) |
| Region3int16 | World and physics | 1/1 (100%) | – | 2/2 (100%) |
| RotationCurveKey | Tweens and sound | 1/1 (100%) | – | 5/5 (100%) |
| Secret | Platform services | – | 4/4 (100%) | – |
| SecurityCapabilities | Scripts and instances | 2/2 (100%) | 3/3 (100%) | – |
| SharedTable | Scripts and instances | 8/8 (100%) | – | – |
| TweenInfo | Tweens and sound | 1/1 (100%) | – | 6/6 (100%) |
| UDim | Input and UI | 1/1 (100%) | – | 2/2 (100%) |
| UDim2 | Input and UI | 3/3 (100%) | 2/2 (100%) | 4/4 (100%) |
| ValueCurveKey | Tweens and sound | 1/1 (100%) | – | 5/5 (100%) |
| Vector2 | World and physics | 3/3 (100%) | 12/12 (100%) | 8/8 (100%) |
| Vector2int16 | World and physics | 1/1 (100%) | – | 4/4 (100%) |
| Vector3 | World and physics | 7/7 (100%) | 13/13 (100%) | 10/10 (100%) |
| Vector3int16 | World and physics | 1/1 (100%) | – | 6/6 (100%) |
| AdReward | Platform services | – | – | – |
| InstanceHandle | Scripts and instances | 1/1 (100%) | 2/2 (100%) | – |
| User | Players and characters | 2/2 (100%) | 1/1 (100%) | 3/3 (100%) |

</details>

### Missing methods, events and callbacks

<details><summary>By class</summary>


</details>

### Missing properties

<details><summary>By class</summary>


</details>

### Missing enum items

<details><summary>By enum</summary>


</details>

### Missing datatype members and globals

<details><summary>By datatype</summary>


</details>

### Missing deprecated members

<details><summary>By class</summary>


</details>

### Classes closed to game scripts

Roblox gives these to plugins (Plugin), Studio's debugger (LocalUser) or its own code (RobloxScript, RobloxEngine) only, by the capability ReflectionService lists.

<details><summary>By class</summary>

| Class | Needs | Members |
| --- | --- | --- |
| AnimationImportData | RobloxScript | 2 |
| AnimationStreamTrack | RobloxScript | 6 |
| AuroraScriptObject | RobloxEngine | 3 |
| BaseImportData | RobloxScript | 5 |
| ChannelSelectorSoundEffect | RobloxScript | 1 |
| Collaborator | RobloxScript | 9 |
| CoreGui | Plugin | 1 |
| DebuggerBreakpoint | LocalUser | 6 |
| DebuggerManager | LocalUser | 9 |
| DebuggerWatch | LocalUser | 1 |
| DockWidgetPluginGui | Plugin | 1 |
| DraggerService | Plugin | 15 |
| ExecutedRemoteCommand | RobloxScript | 4 |
| ExplorerServiceVisibilityService | RobloxScript | 1 |
| GroupImportData | RobloxScript | 3 |
| ImportSession | RobloxScript | 2 |
| LanguageService | RobloxScript | 1 |
| LiveSyncService | RobloxScript | 3 |
| LodDataEntity | RobloxEngine | 1 |
| MaterialImportData | RobloxScript | 11 |
| MeshImportData | RobloxScript | 21 |
| NetworkClient | Plugin | 2 |
| NetworkServer | RobloxEngine | 1 |
| Plugin | Plugin | 2 |
| PluginAction | Plugin | 4 |
| PluginDragEvent | Plugin | 4 |
| PluginGui | Plugin | 2 |
| PluginMenu | Plugin | 2 |
| PluginToolbarButton | Plugin | 3 |
| RTAnimationTracker | RobloxScript | 7 |
| RomarkService | RobloxScript | 1 |
| RootImportData | RobloxScript | 26 |
| RuntimeContentService | RobloxEngine | 3 |
| ScriptDebugger | LocalUser | 22 |
| StudioAttachment | RobloxScript | 5 |
| StudioService | Plugin | 8 |
| TrackerLodController | RobloxScript | 4 |
| VideoDeviceInput | RobloxScript | 4 |
| WebSocketClient | RobloxScript | 6 |
| WebSocketService | RobloxScript | 1 |

</details>

### Classes Roblox refuses to hand out

The API lists these for game scripts, but no script can get one today: Studio answered the only way to each with this error, and this test checks that the simulator raises the same one.

<details><summary>By class</summary>

| Class | The way to one | Roblox's error | Members |
| --- | --- | --- | --- |
| AssetPatchSettings | `Instance.new("AssetPatchSettings")` | Unable to create an Instance of type "AssetPatchSettings" | 3 |
| GlobalSettings | `settings()` | The current thread cannot call 'settings' (lacking capability Plugin) | 2 |
| MLSession | `game:GetService("MLService"):CreateSessionAsync("rbxassetid://1")` | MLService is not enabled | 1 |
| MemoryStoreDistributedCounter | `game:GetService("MemoryStoreService"):GetDistributedCounter("c")` | MemoryStoreDistributedCounter is not enabled. | 2 |
| NetworkMarker | `Instance.new("NetworkMarker")` | Unable to create an Instance of type "NetworkMarker" | 1 |
| NetworkSettings | `settings()` | The current thread cannot call 'settings' (lacking capability Plugin) | 9 |
| PatchMapping | `Instance.new("PatchMapping")` | Unable to create an Instance of type "PatchMapping" | 3 |
| QueueMessage | `game:GetService("QueueService"):GetStandardQueue("q")` | QueueService is not enabled. | 5 |
| StandardQueue | `game:GetService("QueueService"):GetStandardQueue("q")` | QueueService is not enabled. | 3 |
| Studio | `settings()` | The current thread cannot call 'settings' (lacking capability Plugin) | 1 |
| SyncScriptBuilder | `Instance.new("SyncScriptBuilder")` | Unable to create an Instance of type "SyncScriptBuilder" | 4 |
| TaskScheduler | `settings()` | The current thread cannot call 'settings' (lacking capability Plugin) | 4 |
| TerrainIterateOperation | `workspace.Terrain:IterateVoxelsAsync_beta(Region3.new(Vector3.zero, Vector3.one * 16), 4, {})` | Beta is not enabled | 2 |
| TerrainModifyOperation | `workspace.Terrain:ModifyVoxelsAsync_beta(Region3.new(Vector3.zero, Vector3.one * 16), 4, {})` | Beta is not enabled | 2 |
| TerrainReadOperation | `workspace.Terrain:ReadVoxelsAsync_beta(Region3.new(Vector3.zero, Vector3.one * 16), 4, {})` | Beta is not enabled | 1 |
| TerrainWriteOperation | `workspace.Terrain:WriteVoxelsAsync_beta(Region3.new(Vector3.zero, Vector3.one * 16), 4, {})` | Beta is not enabled | 2 |
| OpenCloudApiV1 | `Instance.new("OpenCloudApiV1")` | Unable to create an Instance of type "OpenCloudApiV1" | 0 |

</details>
<!-- parity:end -->
