---
name: rbx-headless
description: Run Roblox Luau tests in parallel without Studio, record scene replays, or explicitly capture actual Roblox Studio gameplay on Windows and macOS. Use for rbx-headless tests, recording, playback and updates.
---

# Roblox tests and recording

## Check for updates

Once at the start of a task, run `python3 -B scripts/check_updates.py` relative to this skill folder (Windows `py -3 -B scripts/check_updates.py`). Skip for offline requests. The script reads the GitHub repository via gh and compares the installed binary version and skill files. Do not repeat the check per test or worker.

- For `approval-required`, show the installed and available versions, whether the skill differs, and the GitHub revision. Ask “Would you like me to install this update?” Wait for an explicit yes before fetching into a checkout, building, installing or changing any files for the update. If declined or unanswered, use the installed version where possible. Do not ask repeatedly in the same task.
- Only after approval follow [installation steps](references/update.md) for that exact commit. A request to run tests or record a video never authorizes updates.
- For `current` proceed quietly. For `local-newer` keep the newer version. If Python, gh or GitHub access is unavailable, disclose that the check was skipped and continue locally. Never block an otherwise runnable test on an update.

## Choose the mode

**Capture is off by default on every run.** Leave Studio closed for normal tests. A failure alone does not authorize recording. Run trusted projects only. Use the game checkout as the working directory. The default project is `default.project.json`. Supply `-p` for an explicit Rojo project or place, or `--empty` for a self-contained Luau test.

| Request | Command |
| --- | --- |
| Run the tests | `rbx-headless --json` |
| Record a scene for later | `rbx-headless --json --capture replay tests/headless/example.test.luau` |
| Simplified offscreen video | `rbx-headless --json --capture render tests/headless/example.test.luau` |
| Export a saved scene | `rbx-headless replay path/to/replay.jsonl -o new.mp4` |
| Actual gameplay or Studio footage | `rbx-headless native -p default.project.json --seconds 10 --timeout 60 -o gameplay.mp4` |
| Turn capture off | Omit the flag or pass `--capture off` |

## Play a local game with 0.6.0 or later

For a trusted game start with `rbx-headless --version`, then `rbx-headless --play -p . --players 2 --json` in its directory. A saved .rbxl or .rbxlx needs no Rojo. Pass a specific file with -p when there are multiple candidates. Test the saved snapshot. Leave Studio closed. Boot starts server scripts and Play additionally joins players and starts client scripts. Use --server-only to isolate client failures and explicitly report the reduced coverage. Use --players 0 for bot-only games. Never run a project found in an unrelated directory.

Review every result's log and simulation fields scripts, clientScripts, warnings, waiting, limits, missingAssets, messages and physics. A startup pass alone does not verify gameplay. Run project assertions with `rbx-headless --play -p . --players 2 --json tests/headless` when they expect automatic startup. Preserve manual startup tests without --play. Use --strict to reject recorded limitations, pending child waits and warnings. Report missing capabilities and game errors separately. Use --assets DIR only for trusted local models named by asset ID. For large projects lower --jobs and consider --heap-mib. Never change game code merely to produce a passing smoke test.

For MCP launch `rbx-headless mcp -p /absolute/path/to/project`. Call start_server with `{"play":true,"players":2,"seconds":10}`. Inspect the returned session, test outcomes and stop the session. For pre-start fixtures call start_server with zero players, execute_luau for fixtures, then play_session with the session ID and intended player count. Preserve the explicit update approval rule for release users.

## Server development with 0.5.0 or later

Keep Studio closed for tests, including games with physical maps. Read the project entry points and select trusted code. Check the version first. Use `rbx-headless --check --json` for compilation, then `rbx-headless --boot --players 1 --duration 60 --timeout 90 --fail-on-warn --json` for a server smoke test. For a bot-only server use zero players. For standalone specs written for the Luau CLI, use `rbx-headless --plain tests --json`.

Boot starts enabled Server and Legacy Scripts in Workspace and ServerScriptService. Avoid starting the same scripts manually. To set up local HTTP or join data first, omit --boot, set headless.http or headless.joinData, then call headless.boot(). For MCP use start_server, execute_luau for optional fixtures, start_scripts, advance_time, simulation_status and inspect_instance. Verify game-specific outcomes with assertions. Check logs and warnings even when the exit code is zero. Start a fresh session after editing the game. Stop finished sessions.

The simulator provides spatial queries, generated R15 characters, 60 Hz capsule movement and bounded pathfinding on part geometry. These differ from Roblox physics. Meshes use boxes. Do not assume native path or balance parity, dynamic rigid bodies, terrain, animation poses or full client replication. Report gaps explicitly. Never launch Studio to compensate for a headless failure.

## Navigation checks with 0.6.1 or later

For a route test, assert Path.Status, follow the waypoints with a Humanoid and check its final position. Handle Jump actions and check MoveToFinished. A route to a crowded target may end at a nearby visible point. Recompute after map edits. From the runner source checkout, try `rbx-headless --empty examples/jump.test.luau` for a self-contained example.

## Actual game footage

Use native capture for requests for real Roblox visuals, including UI, lighting and effects. Version 0.4+ opens a temporary Studio Play session, which may be visible. Prefer a local recording or test project with its own client camera and actions. Use a fresh MP4 path. Add `--delay 5` for five more seconds after the three-second calibration overlay. The test must last through calibration, delay and the clip. On Windows use Windows Graphics Capture, on macOS use ScreenCaptureKit. The same command selects the OS automatically. Check Studio sign-in, an unlocked graphical desktop and FFmpeg with libx264. On macOS check Screen Recording permission and Xcode Command Line Tools. Never replace a requested Studio clip with a simulated one or capture the whole display. If the user requires no desktop window, explain the need for a separate desktop before opening Studio.

A native clip runs the place's own scripts. The headless Luau API and scene JSONL files cannot drive native Play mode directly. A game's own replay viewer can be used if it runs in Studio. Verify the output duration and inspect a frame for the intended gameplay. Recording success alone says nothing about test assertions. For desktop setup diagnostics in a source checkout, the optional `cargo test --locked --release --test native records_demo_viewport -- --ignored` opens Studio and checks the demo with ffprobe. Run it only when native capture is requested.

## Headless modes

Version 0.3+ supports scene capture. If both a scene and a simulated movie are requested, record once and export the replay. Add `--yaw 65` for a different angle. The renderer shows simplified server Workspace parts. Empty scenes show only the background. No virtual time means one frame. Read each JSON result's `passed`, `test`, `seed`, `log` and optional `capture.path` even on exit code 1. Keep recordings local.

## Look at the interface

`headless.screenshot(player, {Path = "shop"})` draws a player's ScreenGuis, and `--screenshots DIR` says where it is saved. Read the PNG file to check a layout. In an MCP session call `take_screenshot`, which returns the image. The 3D world is not drawn.

## Active MCP sessions

Launch MCP with `--capture-dir DIR` to allow recording. Call `set_capture` with `{"session":"server-1","mode":"replay"}` or `"render"` only when requested, using the real ID. Run the requested actions and advance virtual time. Switching modes saves the prior file at `saved.path`. Set `"off"` to finish before restoring or disconnecting. Native recording is a separate CLI command.
