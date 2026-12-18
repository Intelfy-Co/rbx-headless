# Run a game server without Studio

Use a trusted Rojo project, .rbxl or .rbxlx. All examples here run locally. No Studio process, player client executable, login or display is needed. The native recording command remains separate.

For automatic joins, script startup and client replication, see [Play](play.md). This page describes lower-level controls.

## Test an edit

```sh
rbx-headless --check
rbx-headless --boot --players 1 --duration 60 --timeout 90 --fail-on-warn --json
rbx-headless --boot --players 4 --repeat 8 --jobs 4 --timeout 90 tests/headless/round.test.luau
```

The first command compiles scripts. The second starts enabled Legacy and Server Scripts under ServerScriptService and Workspace in full-name order. Boot fails if it finds none. With no test path it only checks startup and the requested virtual duration. Review the final Simulation line and add game-specific assertions before treating a run as a gameplay pass. The third command expects a test you write for your project. Its worker starts a clean server before each test. For example, if the game sets a Round attribute when combat starts, save this as tests/headless/round.test.luau.

```luau
local deadline = time() + 60
repeat
    task.wait(0.25)
until workspace:GetAttribute("Round") or time() >= deadline
assert((workspace:GetAttribute("Round") or 0) > 0, "round did not start")
print(game:GetService("HttpService"):JSONEncode(headless.status()))
```

Use `--plain tests` for standalone Luau specs that depend on the absence of Roblox globals. It skips project discovery and provides relative file imports. This is a test environment with the runner's scheduler, not a full external Luau CLI.

For a fixture that must be ready before startup, omit `--boot` and call `headless.boot()` after setting up the fixture. The function returns paths started on that call and skips scripts already started. Calling `headless.start(script)` explicitly still requests a fresh execution. The `--boot` mode leaves LocalScripts stopped. Call `headless.startClient` or `headless.runClients` for trusted client entry points.

```luau
local http = game:GetService("HttpService")
headless.http = function(method, url, body)
    assert(method == "GET" and url == "https://example.invalid/match")
    return http:JSONEncode({ map = "Practice", round = 1 })
end
headless.joinData = { [1] = { TeleportData = { practice = true } } }
headless.ping = { [1] = 0.04 }
assert(#headless.boot() > 0)
task.wait(2)
assert(headless.status().warnings == 0)
```

Text filtering never reaches Roblox. `TextService:FilterStringAsync`, `Chat:FilterStringAsync` and `Chat:FilterStringForBroadcast` yield one frame, fail when the sending user is not on the server, and append `{method, text, fromUserId, toUserId, context}` to `headless.filtered`. Text passes through unless `headless.filter` is a list of words, which are masked with one `#` per character regardless of case, or a function `(text, fromUserId, toUserId)` that returns the filtered text, with toUserId nil for broadcast text. A TextFilterResult's GetNonChatStringForBroadcastAsync and GetNonChatStringForUserAsync apply the fixture when called; the deprecated GetChatForUserAsync returns an empty string, as in Roblox. Roblox expects filtering on the server; the simulator does not stop a client from calling these.

Badges come from `headless.badges`, badge info keyed by badge ID, such as `{[100] = {Name = "Welcome"}}`; missing fields take Roblox's empty defaults and IsEnabled defaults to true. Ownership lives in `headless.ownedBadges[userId][badgeId]`, which a test can seed with `true`. `AwardBadgeAsync` runs on the server only. It returns false, awarding nothing, when the badge is disabled, the user is not on the server or already owns it, and appends `{userId, badgeId, awarded}` to `headless.badgeAwards`. `UserHasBadgeAsync` and `GetUserBadgesAsync` accept any user on the server and only the local user on a client. GetUserBadgesAsync returns AwardedDate as a table with UnixTimestamp and UnixTimestampMillis, because the simulator has no DateTime. A badge with no fixture raises an error and is reported under `missingBadge`. These calls yield one frame and have no rate limit.

User lookups never reach Roblox. The users are the players in the session and `headless.users`, keyed by user ID, such as `{[42] = {Name = "River", DisplayName = "Riv"}}`; DisplayName defaults to Name. Friendships come from `headless.friends`: a list of friend IDs per user ID, such as `{[1] = {42}}`, or the older `["1:42"] = true` form, and go both ways. `Players:GetUserIdFromNameAsync` (any letter case), `GetNameFromUserIdAsync`, `GetUserThumbnailAsync` and `GetFriendsAsync`, and `Player:IsFriendsWithAsync`, yield one frame and append `{method, value}` to `headless.userLookups`. Unknown users fail with Roblox's errors, and their thumbnail is Roblox's placeholder, an `rbxthumb://` URL for user 0 that is not ready. FriendPages hold 50 friends a page in user ID order, with each friend's `Id`, `Username` and `DisplayName`, and leave out friends who are not users, as Roblox leaves out deleted accounts. `IsFriendsWithAsync` follows `headless.friends` alone. `IsFriendsWithAsync`, and the deprecated `IsFriendsWith`, cache each answer per player on each side, as Roblox does.

Purchase prompts never reach Roblox. `PromptProductPurchase`, `PromptGamePassPurchase` and `PromptPurchase` append `{player, userId, kind, id}` to `headless.purchasePrompts`, with kind `"Product"`, `"GamePass"` or `"Asset"`, and the player answers on the next resumption point. `headless.purchase = true` buys, false or nil (the default) closes the prompt, and a function `(player, kind, id)` decides each prompt. The matching Finished event then fires on the server and on the buyer's client. A bought pass or asset is recorded in `headless.ownedGamePasses[userId][id]` or `headless.ownedAssets[userId][id]`, which `UserOwnsGamePassAsync` and `PlayerOwnsAssetAsync` read; prompting for one already owned finishes unbought. A bought developer product builds a receipt, with CurrencySpent from the product's PriceInRobux in `headless.products`, and calls ProcessReceipt on the server. Each call is appended to `headless.receipts` as `{receipt, decision, error}`. As in Roblox, a receipt that is not granted is offered again when the user buys another product or rejoins, and with no ProcessReceipt callback a receipt is acknowledged automatically (decision `"auto"`). `GetDeveloperProductsAsync` returns one page with every `headless.products` entry, by product ID.

Teleports never leave the worker. `TeleportService:TeleportAsync` runs on the server only, checks its arguments as Roblox does (a place ID below 0, an empty or invalid player list, options that are not a TeleportOptions, more than 50 players, or more than one routing option, ForcePublicServer included), then yields one frame. Each player's teleport is appended to `headless.teleports` as `{method, player, userId, placeId, teleportData, options, privateServerId, result, message}` and decided by `headless.teleport`: nil or true (the default) succeeds, false or an `Enum.TeleportResult` fails, and a function `(player, placeId, options)` returns one of those and an optional message. If the function raises an error, TeleportAsync throws it, as a network failure does, and nobody moves. For a teleported player, `Player.OnTeleport` fires Started, then InProgress, on the server and on the player's own client, and the player leaves on the next resumption point, the way `headless.leave` does. A failed player stays: OnTeleport fires Failed and `TeleportInitFailed` fires on the server and on that player's client with the result, the message and new TeleportOptions for a retry to the same destination. A player who is already teleporting fails with IsTeleporting. With a ReservedServerId, VipServerId, ReservedServerAccessCode or ShouldReserveServer option, TeleportAsync returns a TeleportAsyncResult; ShouldReserveServer makes a new access code, and an access code always maps to the same private server ID. `TeleportOptions:SetTeleportData` keeps a copy of the data, and Instances, functions, signals and threads are removed with a warning, as Roblox removes them with an error in the output. The legacy `Teleport(placeId, player, teleportData)` does not yield and follows the same path on the next resumption point, turning an error from the fixture into a Failure; a client can teleport only its own player. `GetLocalPlayerTeleportData` is client-only and returns the TeleportData in `headless.joinData[userId]`. `SetTeleportSetting` and `GetTeleportSetting` keep a client's settings in `headless.teleportSettings[userId]`, which a test can seed; the server has a separate store. `GetPlayerPlaceInstanceAsync(userId)` runs on the server, yields one frame and returns `true, "", game.PlaceId, game.JobId` for a player on this server, `false, "", PlaceId, JobId` from `headless.userServers[userId]`, or raises an error. Arriving teleport GUIs and `PromptExperienceDetailsAsync` are not simulated.

Groups come from `headless.groups`, keyed by group ID. Each entry can set Name, Description, Owner (`{Name, Id}`), EmblemId, Roles (`{Name, Rank, Id}`, Id defaulting to the rank), `primary` (the user ID whose primary group it is) and `members`, a map from user ID to a rank or a list of ranks. `Player:IsInGroupAsync`, `GetRankInGroupAsync` and `GetRoleInGroupAsync`, and `GroupService:GetGroupsAsync`, `GetGroupInfoAsync` and `GetRolesInGroupAsync` read it on the server and on clients. They yield one frame and are not cached, so a test can change membership mid-run. A user outside a group has rank 0 and the role Guest. GetGroupInfoAsync raises an error for a group with no fixture and reports it under `missingGroup`.

HttpService's GetAsync, PostAsync and RequestAsync only call the local fixture `headless.http(method, url, body, headers)`, which returns a body string for a 200 OK or a response table `{StatusCode, StatusMessage, Headers, Body}`, and can raise to fail the request. A missing StatusMessage is the status code's standard reason phrase, and a nil body is an empty string. Missing fixtures throw. No HTTP requests are issued. Each call yields one frame, runs on the server only and is appended to `headless.httpRequests` as `{method, url, body, headers}`. RequestAsync checks its options as Roblox does and returns Success false for a status outside 200 to 299, where GetAsync and PostAsync raise `HTTP 404 (Not Found)`. PostAsync sends the Content-Type of its HttpContentType. Roblox's limits of 500 requests a minute, and 2500 to apis.roblox.com, apply. Open Cloud requests must use HTTPS, have no `..` in the path and send only the `x-api-key` and `content-type` headers. `HttpService.HttpEnabled` is not checked: requests always reach the fixture. `UrlEncode` percent-encodes every byte that is not an ASCII letter or digit, as Roblox does. Analytics calls append to headless.analytics without delivering events. The warning counter counts calls to the shared warn function, including warnings intentionally emitted by tests. Errors that a game catches and discards cannot be detected automatically.

## Query and move through a world

Run `rbx-headless --empty examples/navigation.test.luau` to create an obstacle, compute a detour, walk a character through the waypoints and check the line of sight after destroying the wall.

- Raycast, Spherecast, Blockcast, Shapecast and GetPartsInPart use a Rust spatial index and Parry geometry. RaycastParams and OverlapParams are values of their own types, as in Roblox: filter arrays are copied in and out, `AddToFilter` extends the filter, and other types are refused. The include and exclude filters (`FilterDescendantsInstances`, `ExcludeInstances` and `IncludeInstances`), collision groups, CanQuery, RespectCanCollide, BruteForceAllSlow (which ignores collision groups, CanQuery and CanCollide) and IgnoreWater are supported. `Margin` grows a cast shape and turns a ray into a sphere cast, and `SizeGradient` scales a cast shape along its path. `Tolerance` grows an overlap query by up to 0.05 studs. Blockcast and Shapecast skip parts the shape starts inside, as in Roblox, and reject sizes over 512 studs and distances over 1024. Shapecast casts the part's own shape, with meshes and unions as boxes. ArePartsTouchingOthers reports whether any listed part overlaps a queryable part outside the list by at least `overlapIgnored` studs (0.0002 by default). Query results and paths are Luau tables. Parts enter the index on the first query or character step. Subsequent changes are applied before queries. The parts counter reports the last synchronized index.
- Blocks, rotated boxes, balls, cylinders and wedges use primitive shapes. Meshes and unions use boxes. Unequal ball and cylinder diameters use the smaller radius. Queries respect collision group filters. Character movement uses solid geometry. Terrain edits use column proxies and welded assembly physics is outside the model.
- Generated R15 characters use a block rig and a swept capsule against placed solids. Move, MoveTo, gravity, jumps, velocity changes, step climbing, sliding, scaling and health use the 60 Hz virtual clock. Characters do not push each other. Loose parts do not have general rigid-body dynamics. Animation tracks keep playback state, Speed and weight without evaluating uploaded poses or fades. A track advances on the virtual clock when `headless.animations` describes its animation (see below), and fires KeyframeReached, its marker signals, DidLoop, Stopped and Ended. Play fires `Animator.AnimationPlayed` and, under a Humanoid, `Humanoid.AnimationPlayed`. Animator:GetPlayingAnimationTracks and Humanoid:GetPlayingAnimationTracks list the tracks that animator started and has not stopped. Tracks do not replicate between server and clients. SetStateEnabled is kept per Humanoid, so the server and each client copy have their own settings, as in Roblox. ChangeState skips a disabled state. Movement reads only Jumping, on the server copy it simulates. In Roblox the owning client's setting decides. Disabling another state does not stop Running, Freefall or Dead. The tween subset supports non-repeating Linear, Sine, Quad, Cubic, Quart, Quint, Circular, Exponential and Back easing.
- Joints are not modelled, so an assembly is one part, except a character, whose direct parts form one assembly rooted at its HumanoidRootPart. GetRootPart, IsGrounded (true when a part of the assembly is anchored) and GetMass follow that rule; mass is the part volume estimate reported under `estimatedMass`. ApplyImpulse, ApplyImpulseAtPosition and ApplyAngularImpulse change an unanchored assembly's velocity by the impulse over its mass, with the root part's box inertia for spin. A character moves with the change, so knockback works; a loose part keeps the new velocity but does not move. A client's impulse affects only its own character and parts given to its player with SetNetworkOwner. GetTouchingParts returns the parts that overlap a part, can collide and are not in its assembly; parts that only share a face do not touch, and a part that cannot collide touches nothing unless its Touched event is connected.
- Collision groups are one set shared by PhysicsService and the workspace's WorldRoot methods, up to 32 including Default. RenameCollisionGroup and UnregisterCollisionGroup fail on a client; renaming does not change parts' CollisionGroup, and an unknown name does nothing. GetRegisteredCollisionGroups lists groups in registration order with a `mask` of the groups each collides with.
- PathfindingService uses bounded A* with separate elevations for stacked floors. The grid step is one to four studs. A failed search with a step above two studs retries at half the step. The runner merges straight, level segments up to the requested waypoint spacing and retains turns and jumps.
- Server updates reach connected client copies on headless.sync(). Spatial queries from a client use the server index and return only mapped replicas. Client-only geometry is excluded. Rendering, device input, network ownership, streaming, live services and timing remain separate validation concerns.
- `Model:TranslateBy` moves every part of a model by the offset, keeping orientation, wherever the model is. `Model:MoveTo` moves the primary part (or the HumanoidRootPart, or the first part) to the position, then raises the model onto the highest part or terrain it would overlap, repeating until nothing is in the way. As the reference page lists Terrain and BaseParts as obstructions without exception, parts that cannot collide and terrain water block it too. Orientation is kept; the reference page only says rotation is not preserved, without saying what it becomes. As in Roblox, MoveTo and BreakJoints do nothing to a model outside a Workspace. `Model:BreakJoints` destroys every JointInstance and WeldConstraint attached to the model's parts, including joints kept outside the model, and kills a Humanoid in the model that requires its neck; other constraints stay. `Instance:FindFirstDescendant` raises "FindFirstDescendant is not enabled", as it does in Roblox.
- Lighting keeps the time of day in minutes after midnight. Writing ClockTime or TimeOfDay (`"H:MM"` or `"H:MM:SS"`) sets both, wrapped into one day, and `SetMinutesAfterMidnight` does the same; a TimeOfDay string in another form leaves the time unchanged. `GetSunDirection` turns 15 degrees an hour from the horizon at 6:00 and tilts by GeographicLatitude less 23.5 degrees, matching Roblox Studio, so the sun is overhead at noon at latitude 23.5. `GetMoonDirection` is opposite in hour with the same tilt, and `GetMoonPhase` is always 0.75. `LightingChanged(false)` fires when a Lighting or Atmosphere property value changes, except GlobalShadows and fog, or a Sky's SkyboxOrientation changes, and `LightingChanged(true)` when a Sky is added or removed or another Sky property changes. A time change fires once. Listening starts with the first access to LightingChanged.

Use these results for iteration, regression tests and screening balance changes. Matching seeds and shape counts do not guarantee the same paths, round winners or card win rates as the Roblox engine. Confirm decisions sensitive to those differences in Roblox.

## Animation fixtures

Uploaded animations are never downloaded. Describe the ones a test relies on in `headless.animations`, keyed by `AnimationId` or by the numeric asset ID:

```luau
headless.animations = {
    ["rbxassetid://507766388"] = {
        length = 0.8, -- seconds at speed 1
        looped = false,
        keyframes = { { name = "Windup", time = 0.1 } },
        markers = { { name = "Hit", time = 0.35, value = "heavy" } },
    },
}
```

A loaded track takes `Length` and `Looped` from its fixture. While it plays, it advances by `Speed` each frame, fires `KeyframeReached` for keyframes not named `Keyframe` and `GetMarkerReachedSignal(name)` with the marker's value, and at the end either loops with DidLoop or stops with Stopped and then Ended. Setting TimePosition jumps the track. A track with no fixture has Length 0 and plays until stopped, as in Roblox before an animation loads; Play records it under `missingAnimation`.

## Navigation checks

Run these commands from a source checkout. Each example creates its own map and follows the waypoints with a simulated Humanoid.

```sh
rbx-headless --empty examples/navigation.test.luau
rbx-headless --empty examples/jump.test.luau
```

The planner projects airborne endpoints down to solid support within about 40 studs. A point slightly inside a platform can project up by at most 1.5 studs. At an obstacle the first or last usable stance can be offset by up to the agent radius plus half a stud. Check where the character lands if a test needs exact contact.

The planner checks the agent capsule along horizontal and vertical segments. It samples the ground between landings and marks short gaps and rises over 1.5 studs as jumps. It allows rises up to five studs with jumping enabled and drops up to 12 studs. These checks approximate a jump. Actual movement depends on speed, gravity and jump power.

A path can miss a narrow opening or an obstacle between samples. The search stops after roughly 4,500 sampled cells per pass. A failed search returns `NoPath` with no waypoints. Recompute after geometry changes. Validate movement with `MoveToFinished` and an assertion on the final position, especially on slopes, thin ledges and stacked floors.
