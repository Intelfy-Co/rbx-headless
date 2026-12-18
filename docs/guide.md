# CLI and Luau API

[Project home](../README.md) · [Agent setup](mcp.md) · [Examples](../examples)

## Quick start for agents

From a game's checkout or worktree, run these commands as needed.

```sh
# Compile every script without starting the game
rbx-headless --check

# Inspect the Rojo build or run assertions directly
rbx-headless -e 'print(#game:GetDescendants())'

# Run your tests in parallel and collect one machine-readable report
rbx-headless tests/headless --jobs 8 --json
```

The current directory's `default.project.json` is built once per invocation with Rojo, into a private temporary directory. Use `-p test.project.json` to select a different project, `-p build/MyGame.rbxl` or `-p place.rbxlx` to reuse a place, or `--empty` to test standalone code. Without a project, tests get an empty DataModel. `--check` needs a place or project. It checks Luau compilation only, so type errors and missing runtime dependencies can still exist.

Run specific files by path, or pass directories to discover `*.test.luau`, `*.spec.luau`, and `*_test.luau` recursively. The same suffixes work for `.lua`. With no file arguments the directory defaults to `tests/headless`. Empty suites fail. A test is a standalone script using assertions, or a script returning one function to run. TestEZ suites require their own harness.

Each invocation uses four workers by default. `-j 8` allows eight. Independent commands with the same temporary directory share eight slots for workers and Rojo builds through OS file locks. Each worker has its own process, data model, Luau VM, module cache, in-memory stores, and log. There is no daemon or shared server port. The default wall timeout is 120 seconds for Play and MCP and 15 seconds for ordinary test workers. `--timeout 60` raises this to one minute. The default Luau heap limit is 256 MiB per worker. Set `--heap-mib` to a value between 32 and 2048. Place data and native allocations use additional memory. Use fewer jobs for large maps.

`--json` returns counts, elapsed milliseconds and an ordered array of results with the file, seed, duration, pass flag and log. Output is capped at 64 KiB per stream per worker. Exit 0 means all tests passed, 1 means a worker failed or timed out, and 2 indicates a setup or argument error. For setup errors the JSON report contains `error`. Invalid CLI syntax prints usage on stderr.

## Example test

Save as `tests/headless/profile.test.luau` or run as a standalone file.

```luau
local players = game:GetService("Players")
local store = game:GetService("DataStoreService"):GetDataStore("Profiles")
local p = assert(players:GetPlayers()[1])
local key = tostring(p.UserId)
assert(store:GetAsync(key) == nil, "worker should have a fresh store")
task.delay(30, function()
    store:SetAsync(key, {coins = 10})
end)
task.wait(31)
assert(store:GetAsync(key).coins == 10)
```

Use `--repeat 64 --seed 42` for 64 independent runs with seeds starting at 42. The seed controls `math.random` and the local `Random.new()` approximation. Read it from `headless.seed`. Wall-clock dates and Roblox's exact RNG sequence are outside this guarantee.

## Simulated multiplayer

`--clients N` is an alias of `--players N`. It creates the initial roster. Client environments start on demand. Pass Luau source text or a replicated LocalScript to the following helpers.

| Helper | Behavior |
| --- | --- |
| `headless.runClients(source, ...)` | Schedule the same program for every connected player. Each starts immediately and can yield. The test waits for their entry points to finish. |
| `headless.client(player, source, ...)` | Execute on one client and wait for its return values. |
| `headless.startClient(player, source, ...)` | Start a background program on one client. |
| `headless.clientGame(player)` | Inspect the client's DataModel from the test. |
| `headless.sync()` | Apply supported server changes to active clients. Pass a player to sync just that client. |

Each client has its own public instance tree, `LocalPlayer`, `_G`, `shared`, random stream and module cache. It sees public services such as ReplicatedStorage and Workspace. ServerStorage contents and server scripts stay on the server. Client code cannot use the simulated DataStore APIs. Joins and leaves sync the roster and fire player events. Disconnects retire scheduled client callbacks.

RemoteEvents support FireServer, FireClient and FireAllClients. RemoteFunctions support InvokeServer and InvokeClient, including yielding handlers. A RemoteEvent message sent before anything is connected waits in order for the first listener, including messages sent before the client starts. Only that listener receives the held messages; a later listener receives only what is sent after it connects. Each queue holds 256 messages per remote, an arbitrary simulator bound. Tables and buffers cross the boundary by value and replicated instances are mapped to the recipient's copy. Create remotes before starting clients or call `headless.sync()` after adding them. Sync handles descendants, names, attributes and simple ValueBase changes. A client-side change stays local. General property replication, streaming, physics ownership and transport delays are outside this model.

Clients interleave cooperatively in one Luau VM per test. Use parallel workers for independent simulations. All clients share one virtual clock. Use `task.wait()` before checking a delayed result, or `--duration 600` to run background tasks for another 600 virtual seconds after the main test body returns. See [the multiplayer example](../examples/multiplayer.test.luau) for a complete inventory round trip.

A RemoteFunction invoked before its callback is assigned waits, in order, until one is. Each remote holds 256 waiting invocations, the same arbitrary bound as the RemoteEvent queue. Past it an invocation is dropped with a warning and never returns. A callback's return values reach the caller only when the scheduler resumes the callback's thread to its end, as in Roblox. If a callback yields and is resumed with `coroutine.resume`, its values go to that `coroutine.resume` call and the invocation never returns. Resume it with `task.spawn(thread)` instead.

## DataStore fault testing

```sh
rbx-headless --datastore-error-rate 0.15 --datastore-latency 500 --simulate-outage 30 --datastore-budget 60 --seed 17 tests/headless
```

All settings default to zero. Each store is private to its worker. Calls consume one simulated request each, including UpdateAsync. Outage and throttle checks happen at request start. An accepted request consumes a budget slot even if an injected fault follows. The configured delay applies before a call succeeds or throws. Injected failures leave stored values unchanged. Keys and values follow the checks Roblox makes before a request: a number key becomes a string, an empty key or one over 50 bytes fails with error 101 or 102, and a value a data store cannot hold, such as a Vector3, an Instance, a function or a string that is not UTF-8, fails with error 104. A rejected key, or a rejected SetAsync value, fails before the request and uses no budget. UpdateAsync reads the current value before it calls the transform, and Roblox charges that read even when the transform returns a value it cannot store, so that call keeps its budget slot. Because the simulator has one budget, the next call of any kind sees that slot used. Stored tables come back as JSON returns them: a table with no length gets string keys, and an array keeps only its sequence. UpdateAsync returns the stored form too, as a later GetAsync would.

| CLI flag | Luau configuration key | Units |
| --- | --- | --- |
| `--datastore-error-rate` | `errorRate` | Seeded probability from 0 to 1, independent of game randomness |
| `--datastore-latency` | `latencyMs` | Virtual milliseconds per request |
| `--simulate-outage` | `outage` | Seconds from start or reconfiguration |
| `--datastore-budget` | `budget` | Shared rolling 60-second limit, zero for unlimited |

Use the [recovery example](../examples/datastore.test.luau) to exercise deterministic retries.

```luau
local faults = headless.datastore
faults.configure({latencyMs=100, outage=2})
faults.failNext("UpdateAsync", 2) -- fail the next two eligible updates
-- Run your game's retry logic here, then inspect the counts.
print(faults.stats().injected)
```

The simulator uses one simplified budget across all operation types and stores. It does not connect to a live experience or reproduce Roblox's per-operation quotas. `DataStoreOptions:SetExperimentalFeatures` is accepted and `GetDataStore` takes the options argument, so libraries such as ProfileStore can start; experimental (v2) semantics are not simulated.

Standard stores keep every version of a key. `SetAsync(key, value, userIds, options)` returns the new version's identifier, and `GetAsync`, `UpdateAsync`, `RemoveAsync`, `GetVersionAsync` and `GetVersionAtTimeAsync` return a DataStoreKeyInfo table after the value, with Version, CreatedTime and UpdatedTime in Unix milliseconds on the virtual clock, and `GetUserIds` and `GetMetadata`. Metadata comes from `DataStoreSetOptions:SetMetadata` or `DataStoreIncrementOptions:SetMetadata`, and an UpdateAsync transform gets the key info and may return UserIds and metadata after the new value. Each version keeps only the UserIds and metadata written with it. RemoveAsync adds a deleted version. `ListVersionsAsync`, `ListKeysAsync` and `DataStoreService:ListDataStoresAsync` return pages taken when they run, in ascending order by default, with page sizes of 1024, 50 and 32 when 0 or omitted. The listing pages' `Cursor` names where the next page starts, and passing it back resumes there. Data stores are listed by name across scopes once they hold a key. Version identifiers are opaque strings that sort in the order they were written; the items in pages, key info and keys are tables, not instances. `GetGlobalDataStore` returns one more store of its own that is not listed. `BatchGetAsync(keys)` works on ordered stores, as in Roblox, returning `{[key] = {value = ...}}` without missing keys and taking one budget slot per key; on a standard store it raises an error. Every new method counts as a request and can be failed with `failNext`.

`DataStoreService:GetOrderedDataStore(name, scope)` returns an in-memory ordered store with GetAsync, SetAsync, UpdateAsync, IncrementAsync, RemoveAsync and `GetSortedAsync(ascending, pageSize, minValue, maxValue)`. Ordered stores are separate from standard stores of the same name and accept integer values only. Keys follow the same checks as standard stores. A non-integer value or argument fails before the request and uses no budget, except a value returned by an UpdateAsync transform, which fails after the read is charged. GetSortedAsync checks its arguments like Roblox, with error 106 for a page size outside 1 to 100 (50 when omitted) or a non-integer minimum or maximum and error 107 when the maximum is below the minimum. Equal values sort by key in ascending string order, in both directions. The returned pages are a snapshot taken when GetSortedAsync runs, so later writes do not change them. `GetCurrentPage()` returns `{key = ..., value = ...}` entries, `IsFinished` is true on the last page, and advancing past it raises "No pages to advance to." Ordered calls use the same budget, outage, latency and fault injection as standard calls. `AdvanceToNextPageAsync` counts as a GetSortedAsync request, so `failNext("GetSortedAsync")` fails the next listing or page advance, and `failNext("GetAsync")` applies to whichever store kind calls GetAsync next.

Cross-server messages stay in the worker, which counts as the only server. `MessagingService:SubscribeAsync(topic, callback)` and `PublishAsync(topic, message)` run on the server only and yield one frame. A published message reaches this server's subscribers, in a table `{Data = ..., Sent = ...}` with Data as a JSON round trip returns it and Sent the server time in Unix seconds. `headless.messaging.publish(topic, data)` delivers a message as if another server sent it, and `headless.messaging.published` lists this server's messages as `{topic, data, sent}`. Disconnecting the returned connection ends the subscription. Topics must be 1 to 80 characters and a message at most 1 kB of JSON. Roblox's per-minute limits apply with this one server: 600 + 240 per player messages sent, 240 subscribe requests, 20 + 8 per player subscriptions, and 120 messages received per topic and 600 in all. A call over a send limit raises an error; a message over a receive limit is dropped and counted in `headless.messaging.dropped`. Messages arrive in order and without delay, and error messages are the simulator's own.

`MemoryStoreService:GetSortedMap`, `GetHashMap` and `GetQueue` return in-memory structures shared by name within the worker. They run on the server only; a client call fails with InvalidClientAccess. Every data call yields one frame and errors use Roblox's status codes, as in `Code: InvalidRequest, Error: ...`. Items expire on the virtual clock after their expiration, up to 3,888,000 seconds, the default. Keys can be numbers, which become strings, and at most 128 characters; values are stored as a JSON round trip returns them, up to 32 KB. A sorted map orders numeric sort keys, then string sort keys, then items with none, and equal sort keys by key. GetRangeAsync bounds are exclusive and refer to ascending order; a bound with a sort key and no key excludes every item with that sort key, and a bound with a key and no sort key refers to the items with no sort key. An UpdateAsync transform runs once and cannot yield, since no other server competes. Queue items come out by priority, then in order of addition. ReadAsync hides the items it returns for the queue object's invisibility timeout and polls every two seconds while the next poll fits within its wait timeout, or forever when it is -1; without allOrNothing, any visible item ends the wait. With none it returns an empty table and a nil ID. ListItemsAsync pages a snapshot of the hash map in key order.

Request units follow Roblox's rules (one per call, one per returned range or read item, one more per two-second read poll, two for a hash map update, one per listed page plus its items) against a quota of 1000 + 120 per player a minute, failing with RequestThrottled. Writes that add memory fail with TotalMemoryOverLimit past 64 KB + 1.2 KB per player seen in the session, counting keys, sort keys and JSON values. `headless.memoryStore.failNext("SetAsync", 2)` fails the next two calls of that method on any structure with InternalError, and `headless.memoryStore.stats()` returns requests, throttled and injected counts, units used in the last minute, memory used and the quota. Per-structure and per-partition limits are not simulated.

## Runtime behavior

See [server boot and spatial simulation](simulation.md) for `--boot`, `--plain`, `--fail-on-warn`, HTTP fixtures, pathfinding and character movement.

- Load game modules with `require(game:GetService("ReplicatedStorage").Shared.Config)`. Within a ModuleScript, `script` refers to the original instance. Scripts and ModuleScripts in a place can also require by string, as in Roblox: `"./X"` starts at `script.Parent`, `"../X"` at `script.Parent.Parent`, `"@self/X"` at `script` and `"@game/X"` at `game`. Other aliases and `.luaurc` files aren't supported. Test files can also require relative files such as `require("../src/shared/Util")`. Inline snippets resolve paths from the current directory.
- Without `--play` or `--boot`, loading a place leaves scripts stopped. See [Play](play.md) for automatic startup. Use `headless.start(serverScript)` for a specific server Script. It runs as a background task. Test code should wait for and assert the observable result.
- Each test starts with one simulated player by default. Use `--players 0` and call `headless.join(42, "River")` after wiring PlayerAdded handlers. Use `headless.leave(player)` to trigger PlayerRemoving and `headless.close()` to fire BindToClose callbacks.
- `Player:Kick(message)` removes the player on the next resumption point, the way `headless.leave` does, and appends `{player, userId, message}` to `headless.kicks`. The message is nil when Roblox would show its default notice: none was given, or a server message is over 500 bytes. A client can kick only its own player.
- `Players:BanAsync(config)` and `UnbanAsync(config)` run on the server while `Players.BanningEnabled` is true, check the config as Roblox documents (1 to 50 positive UserIds, a Duration of -1 or a positive number of seconds, a DisplayReason of at most 400 characters and a PrivateReason of at most 1000), yield one frame and append history items `{Ban, Duration, DisplayReason, PrivateReason, StartTime, PlaceId}` to `headless.banHistory[userId]`, with PlaceId -1 unless ApplyToUniverse is false. A user is banned while the latest item for the universe or for this place is a ban that has not run out on the virtual clock, so an unban lifts only a ban of the same scope. A banned player leaves on the next resumption point, `headless.join` returns nil for a banned user, and a test can seed `headless.banHistory` with bans from other servers. Alternate accounts and device blocks are not modelled, and DisplayReason is not filtered. `GetBanHistoryAsync(userId)` raises an error in Studio, as in Roblox, so run with `--no-studio` or set `headless.studio = false`; it yields one frame and returns BanHistoryPages with every item on one page, oldest first, since Roblox documents neither the page size nor the order.
- A Tool is equipped while its parent is a character, a model with a Humanoid. Moving it in or out, by `Humanoid:EquipTool`, `Humanoid:UnequipTools` or by setting Parent, fires Equipped or Unequipped on that side; the owning client gets its mouse. UnequipTools moves tools to the player's Backpack, and EquipTool on a character with no player removes its other tools. `Tool:Activate` and `Deactivate` fire Activated and Deactivated when the tool is equipped and enabled; a client's call also fires them on the server. A tool that requires a handle and has none fires nothing.
- ContextActionService keeps Roblox's action stack. `GetBoundActionInfo` and `GetAllBoundActionInfo` report each action's stackOrder (lowest priority and oldest first), priorityLevel, inputTypes, createTouchButton when true, and the title, description and image set by `SetTitle`, `SetDescription` and `SetImage`. Rebinding an action clears them and moves it up the stack, and `UnbindAllActions` removes every action. A touch button is made only on a client whose `UserInputService.TouchEnabled` is true, which a test can set, and that has a PlayerGui: the first adds ContextActionGui with a ContextButtonFrame, at most 7 exist, and each is an ImageButton named after its action with an ActionIcon ImageLabel and an ActionTitle TextLabel, a layout of the simulator's own. `GetButton` yields one frame and returns it, or nil. Nothing taps a button. Keyboard keys bound with `BindActivate` activate the equipped tool through `headless.key` unless a bound action sinks the key, and `UnbindActivate` without a key removes every key for that input type. In Roblox the key fires Mouse.Button1Down on the tool's mouse, which then activates it; the simulator calls `Tool:Activate` directly, so a tool that listens on its mouse does not react. ContextActionService is meant for LocalScripts; on the server it keeps bindings that nothing triggers.
- `headless.key(player, key, down)` sends input to a player's client: a KeyCode from the keyboard, or `Enum.UserInputType.MouseButton1`, `MouseButton2` or `MouseButton3` for a mouse button at `headless.mouseLocation`. A gamepad KeyCode such as `Enum.KeyCode.ButtonA` comes from Gamepad1, or from the gamepad passed as a fourth argument, which connects first if needed. `headless.gamepad(player, Enum.UserInputType.Gamepad1, connected)` connects or disconnects one, firing GamepadConnected or GamepadDisconnected and setting GamepadEnabled. UserInputService's `IsKeyDown`, `GetKeysPressed`, `IsMouseButtonPressed`, `GetMouseButtonsPressed`, `GetConnectedGamepads`, `GetGamepadConnected`, `IsGamepadButtonDown` and `GetGamepadState` report what is held; the InputObjects are the tables InputBegan carried, and a gamepad input not yet used has UserInputState.None. Gamepads are Xbox-style with Roblox's 18 standard inputs. `GetStringForKeyCode` follows a US QWERTY keyboard: the unshifted character a key types, such as `"2"` for `KeyCode.At`, or the KeyCode name, with Xbox names for gamepad buttons once a gamepad is connected. The Abbreviated format knows only `LCtrl`, `Bksp` and `Esc`, the examples Roblox documents.
- `TextBox:CaptureFocus` and `ReleaseFocus(submitted)` work on a TextBox in a client's DataModel, firing Focused, FocusLost, and UserInputService's TextBoxFocused and TextBoxFocusReleased; on the server they do nothing. A client focuses one box at a time, and capturing focus clears the text when ClearTextOnFocus is set, as a click does. While a box has focus, `headless.key` keyboard input reaches InputBegan as processed and runs no bound actions, and Return releases the box as submitted. FocusLost from `ReleaseFocus`, or from another box taking focus, carries an InputObject of UserInputType None; Roblox does not document that input.
- `TweenService:Create` returns a Tween instance. Its PlaybackState goes from Begin to Delayed while DelayTime runs, then Playing, Paused, Completed or Cancelled, and fires GetPropertyChangedSignal. `Pause` holds a playing tween's progress for the next `Play`, playing a tween cancels other active tweens of the same instance that animate one of its properties, and a tween whose instance leaves the tree is cancelled. `TweenService:GetValue` gives the eased alpha. TweenInfo is a read-only value compared by its fields. One playback runs to the goals and, when Reverses is set, back again; RepeatCount more playbacks follow, forever when it is negative, each after DelayTime, and a repeat without Reverses starts again from the starting values. Printing a TweenInfo lists its fields in the simulator's own format. Sounds whose length `headless.soundLengths` gives by SoundId play on the virtual clock: TimePosition advances by PlaybackSpeed, a looped sound wraps and fires `DidLoop(soundId, count)`, and others stop and fire Ended. `Play` starts at the TimePosition a script last set, or 0, and `Stop` resets the loop count.
- CollectionService keeps one tag index per DataModel. `GetAllTags` lists, in name order, the tags that an instance inside that DataModel carries, and `TagAdded` and `TagRemoved` fire at the next resumption point when a tag comes into use or goes out of use there, by tagging, untagging or an instance entering or leaving the DataModel.
- A HumanoidDescription keeps its emotes (`AddEmote`, `SetEmotes`, `RemoveEmote`, `SetEquippedEmotes`, firing EmotesChanged and EquippedEmotesChanged) and layered accessories (`SetAccessories`, `GetAccessories`) in its own properties as JSON, so `Clone` copies them; rigid accessories are the comma-separated IDs of HatAccessory and the other accessory properties. `Humanoid:ApplyDescriptionAsync` and `ApplyDescriptionResetAsync` yield one frame, color the rig's body parts, cache a copy as the Humanoid's HumanoidDescription child and fire ApplyDescriptionFinished; no asset is loaded, so accessories, clothing, faces and scales do not change the character. `GetAppliedDescription` returns a copy of the cached description, which spawned characters also have. `Players:GetHumanoidDescriptionFromUserIdAsync(userId)` yields one frame, appends the ID to `headless.avatarLookups` and copies `headless.avatars[userId]`: a HumanoidDescription, or a table of its properties with optional `Accessories`, `Emotes` and `EquippedEmotes` lists. A user without one gets a blank description, recorded under missingAvatar.
- Teams follow Roblox's rules. Setting `Player.Team` sets `TeamColor` and `Neutral`; setting either of those finds the team with that color. `Team:GetPlayers()`, `Team.PlayerAdded` and `Team.PlayerRemoved` follow the result, and a leaving player is removed from its team. A joining player goes to the auto-assignable team with the fewest players, or stays neutral. Team changes reach clients with the other player state.
- Use `headless.send(player, remote, ...)` to fire a RemoteEvent's server handlers. An UnreliableRemoteEvent has the same API and support. Every message arrives in order; drops, reordering and its payload size limit are not modelled. Inspect `headless.messages` for outgoing events. Each entry has `remote`, `player`, and packed `args`. Simulated clients run in the same worker.
- `task.wait`, delayed callbacks, `os.clock`, and Heartbeat use virtual time. The scheduler waits for tasks launched directly through the test file's task API. Background jobs started by modules or signal handlers only run while the test is active. Wait explicitly for their effects. Uncaught task errors fail the test. Outside Play a missing WaitForChild without a timeout raises after five simulated seconds. See [Play timing](play.md#diagnose-timing-and-client-input) for client startup.
- `DateTime` follows Roblox, including its range and error checks, ISO 8601 parsing and format tokens, on the virtual clock: `DateTime.now()` agrees with `os.time()`. Local time is UTC, as on a Roblox server, so the local and universal methods agree. `FormatUniversalTime` and `FormatLocalTime` use en-us names and composite formats for every locale. `PathWaypoint.new` and `Instance.fromExisting` work as in Roblox, and `Path:GetWaypoints()` returns PathWaypoint values.
- `FloatCurveKey`, `RotationCurveKey` and `ValueCurveKey` are mutable values, as in Roblox: Time, Value, Interpolation and the tangents can be set, unset tangents read nil, only a Cubic key takes a RightTangent, and setting another interpolation clears it. Interpolation defaults to Cubic, or Constant for a ValueCurveKey. `Path2DControlPoint.new(position, leftTangent, rightTangent)` is a read-only value whose missing parts are empty UDim2s. These values compare by their fields and print in the simulator's own format. The FloatCurve, RotationCurve, ValueCurve and Path2D instances do not use them yet.
- `settings()` and `UserSettings()` return one GlobalSettings and one UserSettings for the server and for each client, with the children Roblox gives them. `UserSettings():GetService("UserGameSettings")` starts at Roblox's defaults, and `Reset` restores them on the server only. No fast flags or user features exist offline: `GetFFlag`, `GetFVariable` and `IsUserFeatureEnabled` raise Roblox's errors unless the test lists the name in `headless.fastFlags` or `headless.userFeatures`.
- Legacy `[AUTOTEST] FAIL` output fails the run. A driver printing `[AUTOTEST] PASS` must finish with an `[AUTOTEST] SUMMARY` containing `failed=0`.
- The server shims model selected Roblox APIs for logic tests. Unsupported members can raise errors. Exact physics, terrain simulation, native rendering, real purchases, device input and full network replication require engine testing. No automatic Studio fallback occurs. Run trusted projects and tests only.


See [optional scene capture](capture.md) for replay recording and offscreen video.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| The terminal cannot find `rbx-headless` | Add Cargo’s bin directory to PATH and reopen the terminal. |
| The build cannot start Rojo | Check `rojo --version`, use a prebuilt place with `-p`, or use `--empty`. |
| No tests found | Pass the file directly or name it `*.test.luau` under `tests/headless`. |
| A script never runs | Start it with `headless.start` or `headless.startClient`. Loading a place alone runs no game scripts. |
| A client cannot see a remote | Create it before connecting clients, or call `headless.sync()` after parenting it. |
| A test stalls | Check for an event with no sender or an unbounded foreground task. Repeat the failed file with its reported `--seed`. |
