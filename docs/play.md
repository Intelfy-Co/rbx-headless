# Test a saved game

## First run

Use a local copy of a game you trust. In Studio, save the place as a local .rbxl or .rbxlx file. Unsaved edits and published-only changes are outside the snapshot. No plugin, Studio session, account or display is required to test that file. If you already have a Rojo checkout, use the project directory and put Rojo on PATH.

```sh
rbx-headless --play "My Game.rbxl" --players 2 --json
```

From the game directory, `rbx-headless --play --players 2 --json` selects default.project.json or, in its absence, one .project.json, .rbxl or .rbxlx file. An ambiguous directory exits with a list of candidates. Use `-p` with a specific file or directory. A saved place can be tested without Rojo. The runner makes no changes to the place. A new command reloads the snapshot.

The smoke test starts enabled server scripts, joins players, spawns characters when CharacterAutoLoads is enabled, and starts client scripts in separate player environments. It runs ten virtual seconds by default. Play and MCP allow 120 wall seconds per worker action. Use `--duration` and `--timeout` to adjust those clocks independently. With a test file or -e the test determines duration, plus any explicit extra seconds.

## What did the agent actually test?

Check the process exit code and results for every seed. Exit 0 means the scenario completed, 1 means a test failed, and 2 indicates setup or usage errors. Each completed Play result includes a simulation summary. A worker killed on timeout may only have a log.

| Field | What to check |
| --- | --- |
| scripts, clientScripts | Did the intended entry points run for each player? Client script names include the user ID. |
| players, messages, time | Did users remain connected and did the server send the expected events? |
| warnings, waiting | Review warnings and unresolved WaitForChild calls. |
| limits, missingAssets | Review approximations and offline calls, including requested asset IDs. |
| physics | Check that required queries, navigation and movement occurred. |

`RunService:IsStudio()` returns true by default, as in a Studio playtest. Add `--no-studio` to run the game as a live server would see itself, for example when it turns on developer tools in Studio. A test can also set `headless.studio` to change the answer from then on.

Use `--strict` to fail on warnings, recorded compatibility limits or unresolved child waits. Use `--fail-on-warn` for warnings alone. Strict mode only covers detected cases. A script can catch an error or use an unmodeled feature. Write assertions for the game behavior you care about.

## Reproduce a failure

From this repository, run the example in [examples/play](../examples/play). The included client sends a request on join, checks the reply and watches a delayed score update. The test also respawns one player and verifies that the character script ran a second time.

```sh
rbx-headless --play -p examples/play --players 3 --strict --seed 23 --repeat 8 --jobs 4 --json examples/play/round.test.luau
rbx-headless --play -p examples/play --players 3 --strict --seed 23 examples/play/round.test.luau
```

For an existing project, begin with an assertion specific to its startup. This example assumes the game creates a leaderstats folder for each player.

```luau
for _, player in game:GetService("Players"):GetPlayers() do
    assert(player:WaitForChild("leaderstats", 5), player.Name .. " did not get leaderstats")
end
```

Save the test outside the synced game tree, for example in tests/headless/join.test.luau. Run `rbx-headless --play -p . --players 4 --json tests/headless/join.test.luau`. Do not run headless tests on an untrusted place.

## Diagnose timing and client input

Play records unresolved child requests in `waiting`. A WaitForChild without an explicit timeout can resolve as the server finishes loading. Play fails on a pending untimed request after 30 virtual seconds, or at the end of a CLI run if it has been pending for at least five seconds. Strict mode rejects every pending child request. Increase duration for intentionally slow startup.

Use `--warmup 1` to advance the virtual clock one second before startup. Its default is zero. This tests scripts that compare os.clock() with an absolute threshold before initializing state. Report both results if changing the starting time affects the test. The returned time includes warmup. For MCP, advance time before calling play_session.

If the project supplies no PlayerModule, a small local adapter supports GetControls, Enable, Disable and GetMoveVector for WASD. Access is recorded under keyboardControls. The default keyboard controls run with it, at the Input render priority, while the adapter is enabled and DevComputerMovementMode is not Scriptable or ClickToMove (which leaves them only Space to jump): W or Up walks the local character forward, S or Down back, A left and D right, relative to the camera's heading, and Space or a gamepad's ButtonA jumps. Keys typed into a focused TextBox do nothing. The character moves only while a key is held and stops when the last one is released, so server Move and MoveTo calls on a player's character still work, where Roblox's control script moves it every frame. While DevComputerMovementMode is UserChoice and PreferredInput is Gamepad, Roblox's gamepad controls take over instead: moveThumbstick and jumpAction, at Medium priority, walk the character from the lowest-numbered connected gamepad's left thumbstick (`headless.thumbstick`) past a 0.2 dead zone, at its tilt and relative to the camera, and jump it while ButtonA is held, sinking both. In the ClickToMove movement mode (the player's DevComputerMovementMode, or the user's ComputerMovementMode under UserChoice, on a keyboard, mouse or gamepad; the DevTouchMovementMode or the user's TouchMovementMode on touch), a right-click shorter than 0.25 seconds that moves under 5 pixels, or an unprocessed touch tap, walks the local character to the ground under that point along a PathfindingService path, as Roblox's ClickToMoveController does, jumping at Jump waypoints. Two fingers tapped at once activate the equipped tool. With the user's own ClickToMove the keyboard still walks the character, and a movement key cancels the path. The path display and failure animation are not drawn, and seated characters are not driven. While PreferredInput is Touch, Roblox's touch controls run: with a character and GuiService.TouchControlsEnabled, PlayerGui gets a TouchGui with a TouchControlFrame. In the touch movement mode's dynamic thumbstick (DevTouchMovementMode, or the user's TouchMovementMode under UserChoice: Default, DynamicThumbstick, DPad or Thumbpad), a finger that starts in the DynamicThumbstickFrame at the lower left, off other GUI, walks the character relative to the camera toward where it is dragged, reaching WalkSpeed 40 pixels from where it landed past a 4-pixel dead zone (20 and 2 when the frame's shorter side is 500 pixels or less), and the camera ignores that finger. In the Thumbstick mode, Roblox's classic thumbstick, an Active ThumbstickFrame 120 pixels square (70 on small screens) at the lower left, centers itself on a finger that starts on it, which then walks the character toward where it is dragged, reaching WalkSpeed half the frame's width out past a 5% dead zone, and the frame returns when the finger lifts. With either thumbstick or click-to-move, holding the JumpButton at the lower right jumps while the Humanoid can jump. The thumbsticks' images and fades are not drawn. While the local character sits in a VehicleSeat, its move input, before it turns with the camera, sets the seat's ThrottleFloat (forward positive) and SteerFloat (right positive) every frame, and Throttle and Steer to the nearest whole value, on the client and on the server, as Roblox's VehicleController does; they return to 0 when the character gets up. Roblox does not document how Throttle and Steer round an analog input. The seat does not drive motor joints, as Roblox's legacy hinge surfaces did. The default camera turns with the right mouse button held, the Left and Right keys and the right thumbstick, and zooms with the wheel, I and O and ButtonR3, as [simulation](simulation.md) describes. Context actions are evaluated by priority. Set headless.products by product ID, headless.soundLengths by sound ID and headless.animations by animation ID to provide offline data. Sounds with a known length play, loop and end on the virtual clock. No item is purchased or audio played.

## Local dependencies

- Use `--assets models` to supply local InsertService models named by asset ID, for example models/42.rbxm or models/42.rbxmx. Only direct numeric filenames are loaded. Missing assets raise an error and record the ID even if game code catches it. No downloads occur. MCP snapshots the models at session creation.
- For custom fixtures, run a test with `--players 0` and a project, without `--play`. Set headless.http, headless.joinData, headless.assets or headless.policies in the test before calling `headless.play(2, false)`. Policies are keyed by user ID. Asset fixtures are cloneable containers keyed by asset ID. See [simulation](simulation.md).
- To isolate a client failure, add `--server-only` to Play. The server still receives new players and characters. Use zero players for bot-only scripts. Report the narrower test scope.
- For large maps lower the job count before raising `--heap-mib`. The default is 256 MiB of Luau heap per worker. Engine data and spatial indexes use separate native memory.
- In an interactive session use [the MCP guide](mcp.md). `headless.key(player, Enum.KeyCode.E, true)` sends a synthetic key down and false releases it; mouse buttons and gamepads work the same way (see the [guide](guide.md)). `headless.prompt(player, prompt)` checks distance, then presses and releases the prompt, holding it for its HoldDuration. These helpers do not drive the desktop.

## Compatibility boundary

Server scripts run before the first player joins. Play supports enabled server scripts in Workspace and ServerScriptService, explicit server RunContext in ReplicatedStorage, and client entry points in ReplicatedFirst, PlayerScripts, PlayerGui, Backpack, the local character and common client RunContext locations. StarterPlayerScripts, StarterCharacterScripts, StarterGui and StarterPack supply initial copies. Each character also gets Roblox's default Animate LocalScript and Health Script, unless StarterCharacterScripts holds an instance named Animate or Health. Animate has the default script's animation values, weights, ScaleDampeningPercent and PlayEmote hook, and on the owning client plays the idle, walk and run, fall, climb, sit, swim and toolnone animations by the Humanoid's state and move speed, checked every 0.1 seconds as Roblox's script steps, picking among a value's animations by weight; its tracks play on the client's Animator only. The simulator's humanoids go straight to Freefall when they jump, so it plays fall rather than jump. Its standard animations need no `headless.animations` fixture and are not reported as missing under `--strict`. Health regenerates 1% of MaxHealth a second, in one-second steps. A Play client starts its ReplicatedFirst scripts first, then counts as loaded: `game:IsLoaded()` turns true and `game.Loaded` fires, and the other client scripts start, as in Roblox. A client started outside Play is loaded from the start, and the server always is. `Player:HasAppearanceLoaded()` is true once CharacterAppearanceLoaded has fired for the current character. `RunService.PreAnimation` fires every frame with the other frame events. `RunService:IsRunMode()` is false, as in a Studio Play test, unless the test sets `headless.runMode = true` for a Run test while IsStudio is true. Every instance is streamed in, as with streaming off. After a Play client loads, `Workspace.PersistentLoaded` fires with the player on the server and on that client. `Player:RequestStreamAroundAsync` yields one frame and appends `{player, position, timeOut}` to `headless.streamRequests`; `AddReplicationFocus` and `RemoveReplicationFocus` keep `headless.replicationFoci[player]` on the server and do nothing on a client. `Model:AddPersistentPlayer` and `RemovePersistentPlayer` keep a model's players on the server, raising "PersistentPerPlayer player not specified." without a Player as Roblox does, and do nothing on a client; `GetPersistentPlayers` lists the connected ones on the server, and on a client returns the local player when the model persists for it. Default Roblox CoreScripts are absent. Respawns rebuild the character, without fully resetting inventory or GUI. Some runtime insertions and event ordering differ. UserInputService touch events and GuiService menu events can be connected but never fire offline; TextBox focus comes only from `CaptureFocus` and `ReleaseFocus`. Supported server writes normally reach clients on the next heartbeat. Explicit sync remains available. Attribute strings that are not valid UTF-8, such as binary data in a saved place, reach clients with the first copy of an instance. A server script cannot set such a string, and one stored on a service itself is not copied. It is recorded under binaryAttribute.

The physics model samples touch transitions between queryable parts. It approximates masses, layout, animation, terrain, render events and camera input. It does not solve vehicle assemblies, evaluate CSG, render native graphics, simulate live network timing, fetch cloud data, or contact commerce and teleport services. Four-stud ReadVoxels and WriteVoxels operate on edits made during the session. Continuous vertical spans share a box with the top material. Primitive fills are separate proxies. An air fill removes intersecting proxies in full. Saved terrain voxels are not imported. Confirm any result that depends on these differences in the Roblox engine. The runner never opens Studio as a fallback.
