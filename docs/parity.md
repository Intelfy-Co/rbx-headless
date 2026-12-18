# Parity with Roblox

rbx-headless simulates the parts of the Roblox engine that logic tests need. This page tracks how close it is to Roblox in two ways:

- **API coverage**, measured on every `cargo test`: which methods, events, callbacks and properties of commonly used classes exist in the simulator.
- **System behavior**, maintained by hand: how faithfully each engine system behaves, and what it leaves out.

## How to read the coverage numbers

- *Available* means the member exists on a live object of that class in the simulator. A method can be called, an event connected, a callback assigned, or a property read. It does not mean the behavior matches Roblox; the system table below covers that.
- Most readable properties come from the instance model's reflection data and return a default value the simulator never updates. They are reported separately and left out of the headline figure.
- Datatypes and the Roblox globals are counted the same way, in a second headline figure. A datatype's constants, constructors and functions are looked up on its global table, such as `Vector3.new`, and its properties and methods on a value. [`tests/parity/datatypes.json`](../tests/parity/datatypes.json) lists the tracked datatypes.
- The baseline is the members each tracked class defines itself that a game Script can use. It comes from the [Roblox engine API reference](https://create.roblox.com/docs/reference/engine) and leaves out deprecated members, members whose read or call security is not None, and members gated by the PluginOrOpenCloud capability. [`tests/parity/classes.json`](../tests/parity/classes.json) lists the tracked classes.

## Systems

| System | Status | What works, and what is missing |
| --- | --- | --- |
| Script runtime | Simulated | Server Scripts, LocalScripts and ModuleScripts start as in Play. `require` takes an instance or a `./`, `../`, `@self/` or `@game/` path. `task`, `wait`, Heartbeat, `os.clock` and `DateTime` run on a virtual 60 Hz clock. Local time is UTC and dates format in en-us for every locale. `IsStudio()` returns true unless you pass `--no-studio`. Missing: Actors, parallel Luau and SharedTable. |
| Clients and replication | Partial | Each player has its own DataModel, module cache and `_G`. Server changes to names, attributes, tags, simple ValueBase values and selected part and humanoid properties reach clients on the next heartbeat. Missing: general property replication, streaming and network latency. |
| Remote events and functions | Simulated | RemoteEvent, UnreliableRemoteEvent, RemoteFunction, BindableEvent and BindableFunction. Messages and invocations wait for a listener or callback, up to 256 per remote. Tables and buffers are copied and instances are mapped to each side's copy. Missing: unreliable drops, payload size limits and transport delay. |
| DataStores | Partial | Standard and ordered stores, Roblox's key and value checks and error codes, UpdateAsync, and budgets, outages, latency and seeded faults. One budget covers every request type. MessagingService and MemoryStoreService work within the worker, which counts as the only server: messages arrive without delay and memory store updates never conflict. Versions, key info, UserIds and metadata, key and data store listing, and ordered `BatchGetAsync`. Missing: the 4-second GetAsync cache, version expiry and per-structure and per-partition memory store limits. |
| Players and characters | Partial | Joins, leaves, respawns, teams, tools and a generated R15 rig. Humanoids walk, jump, fall, climb steps and slide, and states can be disabled. Animation tracks keep their playback state and, with a fixture, fire keyframe, marker, loop and stop events on the virtual clock; poses are not evaluated. HumanoidDescription emotes and accessory lists, `ApplyDescriptionAsync` coloring the rig and caching the description, and user avatars from fixtures. Missing: loading avatar assets (accessories, clothing, faces and scales) and ragdolls. |
| Physics and spatial queries | Partial | Raycast, Spherecast, Blockcast, Shapecast, GetPartsInPart and touching checks on a spatial index, plus collision groups, touch events, character movement and impulses on characters. Missing: rigid-body dynamics, constraints, CSG and explosions. |
| Terrain | Partial | Fill operations, FillRegion, ReplaceMaterial, cell conversions, and 4-stud ReadVoxels and WriteVoxels on edits made during the session. ReplaceMaterial reaches Fill primitives only when they lie wholly inside the region. Missing: voxels saved in the place. |
| Navigation | Partial | PathfindingService with bounded A*, stacked floors and jumps. Paths report blocking and unblocking obstacles, checked four times a second. A Path is a table, not an Instance. Missing: Costs, PathfindingModifiers and PathfindingLinks. |
| Input and UI | Partial | Synthetic keys, mouse buttons and gamepads (`headless.key`, `headless.gamepad`) and the UserInputService queries over them, ContextActionService priorities, action info, touch buttons on TouchEnabled clients and BindActivate tool activation, ProximityPrompts (`headless.prompt`), and estimated GUI layout and text size. TextBox focus from `CaptureFocus` and `ReleaseFocus`. Touch events and the on-screen keyboard's events can be connected but never fire. Nothing is rendered. |
| Tweens and sound | Partial | Tween instances with Roblox's PlaybackState lifecycle, Pause, repeats, reverses, conflict cancellation and `TweenService:GetValue`, for Linear, Sine, Quad, Cubic, Quart, Quint, Circular, Exponential and Back easing. DelayTime runs before each playback; Roblox does not document whether it also runs before the reverse. Sounds whose length `headless.soundLengths` gives play on the virtual clock, firing Played, Paused, Resumed, Stopped, Ended and DidLoop; playback regions are ignored and no audio is produced. Missing: Bounce and Elastic easing. |
| Platform services | Partial | HttpService, secrets and policy fixtures, local InsertService models, MarketplaceService purchase prompts, receipts and local product data, and analytics counters. Text filtering through a local word list, badges, groups and bans. Teleports through TeleportService are recorded, and teleported players leave, with results from a test fixture. TextChatService delivers messages between clients with filtering, commands and delivery callbacks. LocalizationTables and Translators work on table entries and a cloud table fixture, formatting numbers and dates in en-us for every locale. Missing: social features beyond user, friend and thumbnail lookups (which come from fixtures), team and whisper channels, default chat commands, legacy chat, real purchases, arriving teleport GUIs and `PromptExperienceDetailsAsync`. |
| Rendering and audio | Not simulated | Use [native recording](native.md) to capture a real Studio Play session. |

See [simulation](simulation.md), [Play](play.md) and the [guide](guide.md) for details of each system.

## Roadmap

Features are added in this order, up to ten per run, in runs that repeat until parity is complete. The order puts first what real games call most: APIs that game code uses at startup or in its main loop, where a missing member stops the script; then online services that a test can stand in for with local fixtures; then rarely used or cosmetic APIs. When a feature lands, its box is checked and the pull request is linked. When fewer than ten remain, the next gaps from the coverage lists below are ranked the same way and added.

After the API gaps, the work moves to behavior: each "Missing" entry in the system table above becomes a roadmap item, ranked the same way. Rendering and audio output stay out of scope; [native recording](native.md) covers them.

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
31. [x] **Text chat.** TextChatService `MessageReceived`, `SendingMessage`, `OnIncomingMessage` and `CanUserChatAsync`, and sending through a TextChannel.
32. [x] **Camera and terrain helpers.** `Camera:GetPartsObscuringTarget`, `GetRoll` and `SetRoll`, and `Terrain:WorldToCell`, `CellCenterToWorld`, `FillRegion`, `FillWedge` and `ReplaceMaterial`.
33. [x] **Path events.** `Path.Blocked`, `Path.Unblocked` and `Path:CheckOcclusionAsync`.
34. [x] **Localization.** `LocalizationService:GetTranslatorForPlayerAsync`, `GetTranslatorForLocaleAsync` and `GetCountryRegionForPlayerAsync`.
35. [x] **Bans.** `Players:BanAsync`, `UnbanAsync` and `GetBanHistoryAsync`, with banned players refused when they join.
36. [x] **Secrets.** `HttpService:GetSecret` from a test fixture, and `Secret:AddPrefix` and `AddSuffix`, accepted by the HTTP methods without revealing the value.
37. [x] **Curve keys and 2D paths.** `FloatCurveKey`, `RotationCurveKey`, `ValueCurveKey` and `Path2DControlPoint`.
38. [x] **Catalog search and capabilities.** `CatalogSearchParams`, `SecurityCapabilities` and `Random:Clone`.
39. [ ] **Game loading and frame steps.** `DataModel.Loaded`, `RunService.PreAnimation`, `RunService:IsRunMode` and `Player:HasAppearanceLoaded`. LocalScripts wait for the game to load at startup and step every frame.
40. [ ] **Character accessories and limbs.** `Humanoid:GetAccessories`, `AddAccessory`, `RemoveAccessories`, `GetBodyPartR15`, `GetLimb`, `GetMoveVelocity` and `Humanoid.Touched`, `Player:Move` and `Animator:GetTrackByAnimationId`. Character setup and combat code call them.
41. [ ] **Text bounds.** `TextService:GetTextBoundsAsync`, `GetTextSizeOffsetAsync` and `GetFamilyInfoAsync`, on the simulator's text size estimate. UI code sizes labels at startup.
42. [ ] **Smoothing and camera framing.** `TweenService:SmoothDamp`, `Camera:ZoomToExtents` and `Camera.InterpolationFinished`. Camera scripts call them every frame.
43. [ ] **Part joints and surfaces.** `BasePart:GetJoints`, `GetConnectedParts`, `GetNoCollisionConstraints`, `GetClosestPointOnSurface` and `Resize`, and `Attachment:GetConstraints`, from the joint and constraint instances in the tree. Building and vehicle games walk their welds.
44. [ ] **Secondary mouse input on GUI.** `GuiButton.MouseButton2Down`, `MouseButton2Up` and `SecondaryActivated`, `GuiObject.MouseMoved`, `MouseWheelForward` and `MouseWheelBackward`, and `BasePlayerGui:GetGuiObjectsAtPosition`, driven by synthetic input and the estimated layout.
45. [ ] **Streaming requests and persistent models.** `Player:RequestStreamAroundAsync`, `AddReplicationFocus` and `RemoveReplicationFocus`, `Model:AddPersistentPlayer`, `RemovePersistentPlayer` and `GetPersistentPlayers`, and `Workspace.PersistentLoaded`, with every instance streamed in, as now.
46. [ ] **Friends and invites.** `Player:GetFriendsOnlineAsync`, `GetFriendsInServerAsync`, `GetFriendsInUniverseAsync` and `GetFriendsWhoPlayedAsync`, and `SocialService:PromptGameInvite`, `CanSendGameInviteAsync` and `GameInvitePromptClosed`, from fixtures.
47. [ ] **Subscriptions and bundles.** MarketplaceService's subscription methods (`GetSubscriptionProductInfoAsync`, `GetUserSubscriptionStatusAsync`, `GetUserSubscriptionDetailsAsync`, `GetUserSubscriptionPaymentHistoryAsync`, `PromptSubscriptionPurchase` and its Finished event) and `Players.UserSubscriptionStatusChanged`, `PlayerOwnsBundleAsync`, `PromptBundlePurchase` and `GetUsersPriceLevelsAsync`, from fixtures.
48. [ ] **Group relations, segments and brand policy.** `GroupService:GetAlliesAsync`, `GetEnemiesAsync` and `PromptJoinAsync`, `AnalyticsService:GetPlayerSegmentsAsync` and `PolicyService:CanViewBrandProjectAsync`, from fixtures.
49. [ ] **Place and asset lookups.** `AssetService:GetGamePlacesAsync`, `GetBundleDetailsAsync`, `GetAudioMetadataAsync` and `GetAssetIdsForPackageAsync`, and `InsertService:GetLatestAssetVersionAsync` and `LoadAssetVersion`, from fixtures.
50. [ ] **Legacy chat.** `Chat:Chat`, `Chat.Chatted`, `RegisterChatCallback`, `InvokeChatCallback`, `CanUserChatAsync`, `CanUsersChatAsync` and `SetBubbleChatSettings`. NPC dialogue still calls `Chat:Chat`.
51. [ ] **Text chat channels.** Team and whisper channels and the default chat commands that TextChatService creates, and TextChatCommand's `MatchMode` and `DeliverMessage` once the instance model has them.
52. [ ] **Parallel Luau.** Actors, `Instance:GetActor`, `task.desynchronize` and `task.synchronize`, `RBXScriptSignal:ConnectParallel`, the parallel RunService bindings and SharedTable, run in order on the virtual clock. This is the first item from the Systems table.

## Keeping it current

- `cargo test` runs `tests/parity.rs`, which fails when the coverage below is out of date. After adding or removing an API, run `UPDATE_PARITY=1 cargo test --release --test parity` and commit the updated page.
- To track another class or datatype, add it to `tests/parity/classes.json` or `tests/parity/datatypes.json` with a Luau expression that creates one, then run `python3 tests/parity/refresh.py` and the command above.
- To pick up Roblox API changes, run `python3 tests/parity/refresh.py` again. It reads the API reference pages and rewrites `tests/parity/roblox-api.json`. Members that the reference marks as usable but describes as Studio-only go in `tests/parity/excluded.json`.
- Update the system table by hand when a change alters what a system does.
- Check off a roadmap item, with its pull request, in the change that adds it.

## API coverage

<!-- parity:begin -->
<!-- Generated by tests/parity.rs. Refresh with UPDATE_PARITY=1 cargo test --release --test parity -->

**58% of the methods, events and callbacks** that game scripts can use on the 102 tracked classes are available (417 of 715). The baseline has 1327 members, from the Roblox engine API reference fetched 2026-12-17.

**88% of the datatype constructors and methods and the Roblox globals** that game scripts can use are available (175 of 199), across 44 tracked datatypes. Datatype properties are counted separately.

| Member kind | Available |
| --- | --- |
| Methods | 287/516 (56%) |
| Events | 126/191 (66%) |
| Callbacks | 4/8 (50%) |
| Properties (readable) | 472/612 (77%) |
| Datatype constructors and functions | 77/92 (84%) |
| Datatype methods | 87/96 (91%) |
| Datatype properties | 154/186 (83%) |
| Roblox globals | 11/11 (100%) |

### By area

| Area | Methods | Events and callbacks | Properties (readable) |
| --- | --- | --- | --- |
| Scripts and instances | 57/75 (76%) | 21/31 (68%) | 24/33 (73%) |
| Players and characters | 49/90 (54%) | 37/42 (88%) | 116/168 (69%) |
| World and physics | 56/97 (58%) | 3/6 (50%) | 123/155 (79%) |
| Navigation | 3/5 (60%) | 0/2 (0%) | 1/1 (100%) |
| Networking | 12/12 (100%) | 8/8 (100%) | – |
| Data | 29/32 (91%) | – | 2/3 (67%) |
| Tweens and sound | 10/14 (71%) | 8/8 (100%) | 31/34 (91%) |
| Input and UI | 37/79 (47%) | 47/79 (59%) | 170/212 (80%) |
| Platform services | 34/112 (30%) | 6/23 (26%) | 5/6 (83%) |

### By class

<details><summary>Every tracked class</summary>

| Class | Area | Methods | Events and callbacks | Properties (readable) |
| --- | --- | --- | --- | --- |
| Object | Scripts and instances | 2/2 (100%) | 1/1 (100%) | 1/1 (100%) |
| Instance | Scripts and instances | 25/30 (83%) | 7/8 (88%) | 4/6 (67%) |
| ServiceProvider | Scripts and instances | 2/2 (100%) | 0/3 (0%) | – |
| DataModel | Scripts and instances | 2/2 (100%) | 0/4 (0%) | 9/13 (69%) |
| Folder | Scripts and instances | – | – | – |
| Model | Scripts and instances | 9/12 (75%) | – | 2/3 (67%) |
| PVInstance | Scripts and instances | 2/2 (100%) | – | 0/2 (0%) |
| IntValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| StringValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| BoolValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| NumberValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| ObjectValue | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| LuaSourceContainer | Scripts and instances | – | – | – |
| BaseScript | Scripts and instances | – | – | 3/3 (100%) |
| Script | Scripts and instances | – | – | – |
| LocalScript | Scripts and instances | – | – | – |
| ModuleScript | Scripts and instances | – | – | – |
| CollectionService | Scripts and instances | 8/10 (80%) | 2/2 (100%) | – |
| Debris | Scripts and instances | 1/1 (100%) | – | – |
| RunService | Scripts and instances | 6/14 (43%) | 6/8 (75%) | – |
| Players | Players and characters | 9/16 (56%) | 2/4 (50%) | 5/7 (71%) |
| Player | Players and characters | 8/24 (33%) | 6/6 (100%) | 8/35 (23%) |
| Teams | Players and characters | 1/1 (100%) | – | – |
| Team | Players and characters | 1/1 (100%) | 2/2 (100%) | 2/2 (100%) |
| StarterPlayer | Players and characters | – | – | 25/25 (100%) |
| StarterPack | Players and characters | – | – | – |
| Humanoid | Players and characters | 13/25 (52%) | 16/19 (84%) | 28/33 (85%) |
| HumanoidDescription | Players and characters | 8/8 (100%) | 2/2 (100%) | 29/41 (71%) |
| Animator | Players and characters | 2/4 (50%) | 1/1 (100%) | 1/2 (50%) |
| Animation | Players and characters | – | – | 2/2 (100%) |
| AnimationTrack | Players and characters | 5/9 (56%) | 4/4 (100%) | 8/9 (89%) |
| BackpackItem | Players and characters | – | – | 2/2 (100%) |
| Tool | Players and characters | 2/2 (100%) | 4/4 (100%) | 6/10 (60%) |
| Workspace | World and physics | 1/7 (14%) | 0/1 (0%) | 34/35 (97%) |
| WorldRoot | World and physics | 17/17 (100%) | – | – |
| BasePart | World and physics | 13/25 (52%) | 2/2 (100%) | 34/44 (77%) |
| FormFactorPart | World and physics | – | – | – |
| Part | World and physics | – | – | 1/1 (100%) |
| MeshPart | World and physics | 0/1 (0%) | – | 7/7 (100%) |
| Attachment | World and physics | 0/1 (0%) | – | 2/11 (18%) |
| WeldConstraint | World and physics | – | – | 2/4 (50%) |
| Terrain | World and physics | 8/24 (33%) | – | 7/9 (78%) |
| Camera | World and physics | 4/9 (44%) | 0/1 (0%) | 10/17 (59%) |
| Explosion | World and physics | – | 0/1 (0%) | 7/8 (88%) |
| PhysicsService | World and physics | 8/8 (100%) | – | – |
| Lighting | World and physics | 5/5 (100%) | 1/1 (100%) | 19/19 (100%) |
| PathfindingService | Navigation | 1/2 (50%) | – | – |
| Path | Navigation | 2/3 (67%) | 0/2 (0%) | 1/1 (100%) |
| BaseRemoteEvent | Networking | – | – | – |
| RemoteEvent | Networking | 3/3 (100%) | 2/2 (100%) | – |
| UnreliableRemoteEvent | Networking | 3/3 (100%) | 2/2 (100%) | – |
| RemoteFunction | Networking | 2/2 (100%) | 2/2 (100%) | – |
| BindableEvent | Networking | 1/1 (100%) | 1/1 (100%) | – |
| BindableFunction | Networking | 1/1 (100%) | 1/1 (100%) | – |
| MessagingService | Networking | 2/2 (100%) | – | – |
| DataStoreService | Data | 5/6 (83%) | – | – |
| GlobalDataStore | Data | 6/6 (100%) | – | – |
| DataStore | Data | 4/4 (100%) | – | – |
| OrderedDataStore | Data | 1/1 (100%) | – | – |
| Pages | Data | 2/2 (100%) | – | 1/1 (100%) |
| DataStorePages | Data | – | – | – |
| DataStoreOptions | Data | 1/1 (100%) | – | 0/1 (0%) |
| MemoryStoreService | Data | 3/3 (100%) | – | – |
| HttpService | Data | 7/9 (78%) | – | 1/1 (100%) |
| TweenService | Tweens and sound | 2/3 (67%) | – | – |
| TweenBase | Tweens and sound | 3/3 (100%) | 1/1 (100%) | 1/1 (100%) |
| Tween | Tweens and sound | – | – | 2/2 (100%) |
| SoundService | Tweens and sound | 1/4 (25%) | – | 11/11 (100%) |
| Sound | Tweens and sound | 4/4 (100%) | 7/7 (100%) | 17/20 (85%) |
| UserInputService | Input and UI | 13/24 (54%) | 15/26 (58%) | 11/16 (69%) |
| ContextActionService | Input and UI | 13/14 (93%) | 0/2 (0%) | – |
| GuiService | Input and UI | 2/18 (11%) | 2/2 (100%) | 2/11 (18%) |
| ProximityPromptService | Input and UI | – | 5/8 (63%) | 3/3 (100%) |
| ProximityPrompt | Input and UI | 0/2 (0%) | 6/8 (75%) | 15/15 (100%) |
| ClickDetector | Input and UI | – | 4/4 (100%) | 3/3 (100%) |
| StarterGui | Input and UI | 4/4 (100%) | – | 4/4 (100%) |
| BasePlayerGui | Input and UI | 0/1 (0%) | – | – |
| PlayerGui | Input and UI | 0/2 (0%) | 0/1 (0%) | 1/3 (33%) |
| LayerCollector | Input and UI | – | – | 3/3 (100%) |
| ScreenGui | Input and UI | – | – | 5/5 (100%) |
| GuiBase2d | Input and UI | – | 0/1 (0%) | 9/10 (90%) |
| GuiObject | Input and UI | – | 7/16 (44%) | 24/26 (92%) |
| Frame | Input and UI | – | – | 1/1 (100%) |
| GuiButton | Input and UI | – | 5/8 (63%) | 6/6 (100%) |
| TextButton | Input and UI | – | – | 17/23 (74%) |
| TextLabel | Input and UI | – | – | 17/23 (74%) |
| TextBox | Input and UI | 3/3 (100%) | 3/3 (100%) | 23/30 (77%) |
| ImageLabel | Input and UI | – | – | 11/12 (92%) |
| ImageButton | Input and UI | – | – | 15/16 (94%) |
| TextService | Input and UI | 2/6 (33%) | – | – |
| LocalizationService | Input and UI | 0/5 (0%) | – | 0/2 (0%) |
| MarketplaceService | Platform services | 7/25 (28%) | 4/9 (44%) | – |
| TeleportService | Platform services | 7/9 (78%) | 2/2 (100%) | – |
| BadgeService | Platform services | 4/4 (100%) | – | – |
| PolicyService | Platform services | 1/2 (50%) | – | – |
| GroupService | Platform services | 3/6 (50%) | – | – |
| SocialService | Platform services | 0/14 (0%) | 0/5 (0%) | – |
| AnalyticsService | Platform services | 9/10 (90%) | – | – |
| InsertService | Platform services | 1/6 (17%) | – | – |
| AssetService | Platform services | 0/23 (0%) | – | – |
| TextChatService | Platform services | 0/5 (0%) | 0/6 (0%) | 3/4 (75%) |
| Chat | Platform services | 2/8 (25%) | 0/1 (0%) | 2/2 (100%) |

</details>

### By datatype

<details><summary>Every tracked datatype</summary>

| Datatype | Area | Constructors and functions | Methods | Properties |
| --- | --- | --- | --- | --- |
| Axes | World and physics | 1/1 (100%) | – | 9/9 (100%) |
| BrickColor | World and physics | 13/13 (100%) | – | 8/8 (100%) |
| CFrame | World and physics | 11/11 (100%) | 31/31 (100%) | 18/18 (100%) |
| CatalogSearchParams | Platform services | 0/1 (0%) | – | 0/14 (0%) |
| Color3 | Input and UI | 5/5 (100%) | 7/7 (100%) | 6/6 (100%) |
| ColorSequence | Input and UI | 1/1 (100%) | – | 1/1 (100%) |
| ColorSequenceKeypoint | Input and UI | 1/1 (100%) | – | 2/2 (100%) |
| Content | Scripts and instances | 3/3 (100%) | – | 3/3 (100%) |
| DateTime | Scripts and instances | 6/6 (100%) | 5/5 (100%) | 2/2 (100%) |
| Enum | Scripts and instances | – | 3/3 (100%) | – |
| EnumItem | Scripts and instances | – | – | 3/3 (100%) |
| Enums | Scripts and instances | – | 1/1 (100%) | – |
| Faces | World and physics | 1/1 (100%) | – | 6/6 (100%) |
| FloatCurveKey | Tweens and sound | 0/1 (0%) | – | 0/5 (0%) |
| Font | Input and UI | 4/4 (100%) | – | 4/4 (100%) |
| Instance | Scripts and instances | 2/2 (100%) | – | – |
| NumberRange | Tweens and sound | 1/1 (100%) | – | 2/2 (100%) |
| NumberSequence | Tweens and sound | 1/1 (100%) | – | 1/1 (100%) |
| NumberSequenceKeypoint | Tweens and sound | 1/1 (100%) | – | 3/3 (100%) |
| OverlapParams | World and physics | 1/1 (100%) | 1/1 (100%) | 9/9 (100%) |
| Path2DControlPoint | Input and UI | 0/1 (0%) | – | 0/3 (0%) |
| PathWaypoint | Navigation | 1/1 (100%) | – | 3/3 (100%) |
| PhysicalProperties | World and physics | 1/1 (100%) | – | 6/6 (100%) |
| RBXScriptConnection | Scripts and instances | – | 1/1 (100%) | 1/1 (100%) |
| RBXScriptSignal | Scripts and instances | – | 3/4 (75%) | – |
| Random | Scripts and instances | 1/1 (100%) | 4/5 (80%) | – |
| Ray | World and physics | 1/1 (100%) | 2/2 (100%) | 4/4 (100%) |
| RaycastParams | World and physics | 1/1 (100%) | 1/1 (100%) | 10/10 (100%) |
| RaycastResult | World and physics | – | – | 5/5 (100%) |
| Rect | Input and UI | 1/1 (100%) | – | 4/4 (100%) |
| Region3 | World and physics | 1/1 (100%) | 1/1 (100%) | 2/2 (100%) |
| Region3int16 | World and physics | 1/1 (100%) | – | 2/2 (100%) |
| RotationCurveKey | Tweens and sound | 0/1 (0%) | – | 0/5 (0%) |
| Secret | Platform services | – | 0/4 (0%) | – |
| SecurityCapabilities | Scripts and instances | 0/2 (0%) | 0/3 (0%) | – |
| SharedTable | Scripts and instances | 0/8 (0%) | – | – |
| TweenInfo | Tweens and sound | 1/1 (100%) | – | 6/6 (100%) |
| UDim | Input and UI | 1/1 (100%) | – | 2/2 (100%) |
| UDim2 | Input and UI | 3/3 (100%) | 2/2 (100%) | 4/4 (100%) |
| ValueCurveKey | Tweens and sound | 0/1 (0%) | – | 0/5 (0%) |
| Vector2 | World and physics | 3/3 (100%) | 12/12 (100%) | 8/8 (100%) |
| Vector2int16 | World and physics | 1/1 (100%) | – | 4/4 (100%) |
| Vector3 | World and physics | 7/7 (100%) | 13/13 (100%) | 10/10 (100%) |
| Vector3int16 | World and physics | 1/1 (100%) | – | 6/6 (100%) |

</details>

### Missing methods, events and callbacks

<details><summary>By class</summary>

- **Instance:** GetActor, GetStyled, GetStyledPropertyChangedSignal, IsPropertyModified, ResetPropertyToDefault, StyledPropertiesChanged
- **ServiceProvider:** Close, ServiceAdded, ServiceRemoving
- **DataModel:** GraphicsQualityChangeRequest, Loaded, ServerLowMemoryWarning, ServerRestartScheduled
- **Model:** AddPersistentPlayer, GetPersistentPlayers, RemovePersistentPlayer
- **CollectionService:** CreateCollection, GetCollections
- **RunService:** BindToAnimation, BindToAnimationParallel, BindToSimulation, BindToSimulationParallel, GetPredictionStatus, IsResimulating, IsRunMode, PreAnimation, Rollback, SetPredictionMode
- **Players:** BanAsync, CreateHumanoidModelFromUserIdAsync, GetBanHistoryAsync, GetCharacterAppearanceInfoAsync, GetHumanoidDescriptionFromOutfitIdAsync, GetProfileConfigurationFromUserIdAsync, PlayerMembershipChanged, UnbanAsync, UserSubscriptionStatusChanged
- **Player:** AddReplicationFocus, ClearCachedAvatarAppearance, ClearCharacterAppearance, GetCameraState, GetFriendsInServerAsync, GetFriendsInUniverseAsync, GetFriendsOnlineAsync, GetFriendsWhoPlayedAsync, HasAppearanceLoaded, IsVerified, LoadCharacterWithAvatarRulesAsync, LoadCharacterWithHumanoidDescriptionAsync, Move, PromptAgeCheck, RemoveReplicationFocus, RequestStreamAroundAsync
- **Humanoid:** AddAccessory, ApplyAvatarRulesAsync, BuildRigFromAttachments, GetAccessories, GetBodyPartR15, GetCanCollideOnDeath, GetLimb, GetMoveVelocity, GetRelativeVelocityAtFloor, PlayEmoteAsync, Ragdoll, RemoveAccessories, ReplaceBodyPartR15, Strafing, Touched
- **Animator:** ApplyJointVelocities, GetTrackByAnimationId
- **AnimationTrack:** GetParameter, GetParameterDefaults, GetTimeOfKeyframe, SetParameter
- **Workspace:** GetNumAwakeParts, GetPhysicsThrottling, GetRealPhysicsFPS, JoinToOutsiders, PGSIsEnabled, PersistentLoaded, UnjoinFromOutsiders
- **BasePart:** AngularAccelerationToTorque, BindToCollisionSummaries, GetClosestPointOnSurface, GetConnectedParts, GetJoints, GetNetworkOwnershipAuto, GetNoCollisionConstraints, IntersectAsync, Resize, SubtractAsync, TorqueToAngularAcceleration, UnionAsync
- **MeshPart:** ApplyMesh
- **Attachment:** GetConstraints
- **Terrain:** CellCenterToWorld, CellCornerToWorld, CopyRegion, CountCells, FillRegion, FillWedge, GetMaterialSlot, PasteRegion, ReadVoxelChannels, ReplaceMaterial, ResetMaterialSlot, SetMaterialSlot, WorldToCell, WorldToCellPreferEmpty, WorldToCellPreferSolid, WriteVoxelChannels
- **Camera:** GetPartsObscuringTarget, GetRenderCFrame, GetRoll, InterpolationFinished, SetRoll, ZoomToExtents
- **Explosion:** Hit
- **PathfindingService:** FindPathAsync
- **Path:** Blocked, CheckOcclusionAsync, Unblocked
- **DataStoreService:** SetRateLimitForRequestType
- **HttpService:** CreateWebStreamClient, GetSecret
- **TweenService:** SmoothDamp
- **SoundService:** GetListener, GetMixerTime, SetListener
- **UserInputService:** CreateVirtualInput, DeviceAccelerationChanged, DeviceGravityChanged, DeviceRotationChanged, GamepadSupports, GetDeviceAcceleration, GetDeviceGravity, GetDeviceRotation, GetImageForKeyCode, GetNavigationGamepads, GetSupportedGamepadKeyCodes, IsNavigationGamepad, PointerAction, RecenterUserHeadCFrame, SetNavigationGamepad, TouchDrag, TouchLongPress, TouchPan, TouchPinch, TouchRotate, TouchSwipe, TouchTapInWorld
- **ContextActionService:** GetCurrentLocalToolIcon, LocalToolEquipped, LocalToolUnequipped
- **GuiService:** AddSelectionParent, AddSelectionTuple, CloseInspectMenu, DismissNotification, GetEmotesMenuOpen, GetGameplayPausedNotificationEnabled, GetInsetArea, GetInspectMenuEnabled, InspectPlayerFromHumanoidDescription, InspectPlayerFromUserId, RemoveSelectionGroup, Select, SendNotification, SetEmotesMenuOpen, SetGameplayPausedNotificationEnabled, SetInspectMenuEnabled
- **ProximityPromptService:** IndicatorHidden, IndicatorShown, PromptTriggerEnded
- **ProximityPrompt:** IndicatorHidden, IndicatorShown, InputHoldBegin, InputHoldEnd
- **BasePlayerGui:** GetGuiObjectsAtPosition
- **PlayerGui:** GetTopbarTransparency, SetTopbarTransparency, TopbarTransparencyChangedSignal
- **GuiBase2d:** SelectionChanged
- **GuiObject:** MouseMoved, MouseWheelBackward, MouseWheelForward, TouchLongPress, TouchPan, TouchPinch, TouchRotate, TouchSwipe, TouchTap
- **GuiButton:** MouseButton2Down, MouseButton2Up, SecondaryActivated
- **TextService:** FilterAndTranslateStringAsync, GetFamilyInfoAsync, GetTextBoundsAsync, GetTextSizeOffsetAsync
- **LocalizationService:** GetCorescriptLocalizations, GetCountryRegionForPlayerAsync, GetTableEntries, GetTranslatorForLocaleAsync, GetTranslatorForPlayerAsync
- **MarketplaceService:** BindReceiptHandler, GetRobloxSubscriptionDetailsAsync, GetSubscriptionProductInfoAsync, GetUserSubscriptionDetailsAsync, GetUserSubscriptionPaymentHistoryAsync, GetUserSubscriptionStatusAsync, GetUsersPriceLevelsAsync, OpenShop, PlayerOwnsBundleAsync, PromptBulkPurchase, PromptBulkPurchaseFinished, PromptBundlePurchase, PromptBundlePurchaseFinished, PromptCancelSubscription, PromptPremiumPurchaseFinished, PromptRobloxSubscriptionPurchase, PromptRobloxSubscriptionPurchaseFinished, PromptRobuxTransferAsync, PromptSubscriptionPurchase, PromptSubscriptionPurchaseFinished, PromptVIPServerPurchase, RankProductsAsync, RecommendTopProductsAsync
- **TeleportService:** GetArrivingTeleportGui, PromptExperienceDetailsAsync
- **PolicyService:** CanViewBrandProjectAsync
- **GroupService:** GetAlliesAsync, GetEnemiesAsync, PromptJoinAsync
- **SocialService:** CallInviteStateChanged, CanSendCallInviteAsync, CanSendGameInviteAsync, GameInvitePromptClosed, GetEventRsvpStatusAsync, GetExperienceEventAsync, GetPartyAsync, GetPlayersByPartyId, GetUpcomingExperienceEventsAsync, HideSelfView, OnCallInviteInvoked, PhoneBookPromptClosed, PromptFeedbackSubmissionAsync, PromptGameInvite, PromptLinkSharingAsync, PromptPhoneBook, PromptRsvpToEventAsync, ShareSheetClosed, ShowSelfView
- **AnalyticsService:** GetPlayerSegmentsAsync
- **InsertService:** CreateMeshPartAsync, GetFreeDecalsAsync, GetFreeModelsAsync, GetLatestAssetVersionAsync, LoadAssetVersion
- **AssetService:** ComposeDecalAsync, CreateAssetAsync, CreateAssetVersionAsync, CreateDataModelContentAsync, CreateDecalAsync, CreateEditableImage, CreateEditableImageAsync, CreateEditableMesh, CreateEditableMeshAsync, CreateMeshPartAsync, CreatePlaceAsync, CreatePlaceInPlayerInventoryAsync, CreatePlatformContentAsync, CreateSurfaceAppearanceAsync, GetAssetIdsForPackageAsync, GetAudioMetadataAsync, GetBundleDetailsAsync, GetGamePlacesAsync, LoadAssetAsync, PromptCreatePlatformContentAsync, PromptImportAnimationClipFromVideoAsync, SavePlaceAsync, SearchAudioAsync
- **TextChatService:** BubbleDisplayed, CanUserChatAsync, CanUsersChatAsync, CanUsersDirectChatAsync, DisplayBubble, GetChatGroupsAsync, MessageReceived, OnBubbleAdded, OnChatWindowAdded, OnIncomingMessage, SendingMessage
- **Chat:** CanUserChatAsync, CanUsersChatAsync, Chat, Chatted, InvokeChatCallback, RegisterChatCallback, SetBubbleChatSettings

</details>

### Missing datatype members and globals

<details><summary>By datatype</summary>

- **CatalogSearchParams:** AssetTypes, BundleTypes, CategoryFilter, CreatorId, CreatorName, CreatorType, IncludeOffSale, Limit, MaxPrice, MinPrice, SalesTypeFilter, SearchKeyword, SortAggregation, SortType, new
- **FloatCurveKey:** Interpolation, LeftTangent, RightTangent, Time, Value, new
- **Path2DControlPoint:** LeftTangent, Position, RightTangent, new
- **RBXScriptSignal:** ConnectParallel
- **Random:** Clone
- **RotationCurveKey:** Interpolation, LeftTangent, RightTangent, Time, Value, new
- **Secret:** AddPrefix, AddSuffix, addPrefix, addSuffix
- **SecurityCapabilities:** Add, Contains, Remove, fromCurrent, new
- **SharedTable:** clear, clone, cloneAndFreeze, increment, isFrozen, new, size, update
- **ValueCurveKey:** Interpolation, LeftTangent, RightTangent, Time, Value, new

</details>
<!-- parity:end -->
