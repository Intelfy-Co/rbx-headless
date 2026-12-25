# Local agent server

Run `rbx-headless mcp` in a game checkout or select a project explicitly. A client launches the executable and exchanges [MCP messages over stdio](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports). The server waits for input when started directly. It opens no port or Studio window.

```sh
rbx-headless mcp --project /absolute/path/to/default.project.json
rbx-headless mcp --empty
```

For an MCP client using JSON configuration, the following starts an empty simulator. Replace `--empty` with `--project` and a separate absolute path argument to load a place. Use an absolute executable path if the desktop application's PATH omits your local bin directory.

```json
{
  "mcpServers": {
    "rbx-headless": {
      "command": "rbx-headless",
      "args": ["mcp", "--empty"]
    }
  }
}
```

For Codex, add a server entry for the checkout you want to test.

```toml
[mcp_servers.rbx-headless]
command = "rbx-headless"
args = ["mcp", "--project", "/absolute/path/to/default.project.json"]
```

Keep this server local to trusted agents and trusted places. It executes supplied Luau. Relative file imports are disabled in MCP sessions. Only modules inside the pinned place can be required. Client isolation models game behavior and is not a security boundary.

## Play a game

Launch `rbx-headless mcp -p /absolute/path/to/game.rbxl` or supply a directory. For local models add `--assets /absolute/path/to/models`. Pass these arguments to `start_server` to start a game in one call.

```json
{"play":true,"players":2,"seconds":10,"seed":7}
```

Use the returned session ID in later calls. Review `value.scripts`, `value.clientScripts`, `value.waiting`, `value.warnings`, `value.limits` and `value.missingAssets`. Use `inspect_instance` or `execute_luau` to test actual outcomes. Include a userId for a client view. Use `stop_server` when done. An action failure can discard its worker, which is rebuilt from prior successful actions. Always check `isError`.

For fixtures, start with `{"players":0}`, set up local data via `execute_luau`, then call `play_session` with the returned session ID, players and seconds. Supply `serverOnly:true` for server-only tests. See the [Play guide](play.md) for compatibility limits.

## Run a project after an edit

1. Start a session with `start_server`. Each new session builds or copies the configured project. Existing sessions keep their previous source.
2. If needed, install a local fixture with `execute_luau` before calling `start_scripts`. This starts eligible server scripts once and returns their paths. Check that your entry point appears.
3. Call `advance_time` with a short interval. Read `simulation_status` for virtual time, players, started scripts, warnings, analytics count and physics counters. Read each action’s log for warning text. Use `inspect_instance` to verify game-specific properties.
4. Save a named snapshot, take an action and inspect the result. Restore the snapshot to try a second action with the same initial inputs. Restore replays the command history and can reject divergent output.
5. Stop the session with `stop_server` and start another after changing project files.

See the [simulation guide](simulation.md) for supported APIs and fidelity limits.

## First session

Call the following tools in order, substituting the ID returned by `start_server`. A fresh connection assigns `server-1` first. The second call creates a server RemoteFunction. The third runs a client request against it.

| Tool | JSON arguments |
| --- | --- |
| `start_server` | `{"players":2,"seed":7}` |
| `execute_luau` | `{"session":"server-1","code":"local f=Instance.new('RemoteFunction') f.Name='Quote' f.Parent=game:GetService('ReplicatedStorage') f.OnServerInvoke=function(p,n) return p.UserId*n end"}` |
| `simulate_action` | `{"session":"server-1","userId":2,"path":"ReplicatedStorage.Quote","args":[12]}` |
| `snapshot_state` | `{"session":"server-1","name":"clean"}` |
| `configure_datastore` | `{"session":"server-1","outage":10,"latencyMs":250}` |
| `execute_luau` | `{"session":"server-1","code":"local db=game:GetService('DataStoreService'):GetDataStore('Shop') return pcall(db.SetAsync,db,'key',1)"}` |
| `restore_state` | `{"session":"server-1","name":"clean"}` |
| `stop_server` | `{"session":"server-1"}` |

Expect the first remote call to return 24. The attempted save returns false and increments the outage counter. The restore returns to virtual time zero. The stop discards all state.

## Tool reference

`list_servers` and `start_server` are connection-level calls. Every other tool takes a `session` string. Tool results include both text and structured JSON. Simulation steps expose the first return value, log text, virtual time, player count, outbound message count and DataStore counters.

| Tool | Additional arguments and behavior |
| --- | --- |
| `start_server` | Optional `players` and `seed`, both default to 1. With `play:true`, also accepts `seconds` and `serverOnly`. Pins a fresh place build. |
| `play_session` | Fresh zero-player session. Accepts `players`, `seconds` and `serverOnly`. |
| `list_servers` | Returns the active session IDs. |
| `stop_server` | Discards the worker and snapshots. To test shutdown handlers first run `headless.close()`, which waits for them to return. |
| `spawn_player` | Positive integer `userId` and optional `name`. |
| `disconnect_player` | `userId` to disconnect. |
| `execute_luau` | `code` and optional `userId` to run as a client. Use `_G` or a ModuleScript to persist values between calls. Return a JSON-compatible value. |
| `inspect_instance` | Dot or slash `path` under game, optional `properties` string array, optional client `userId`. |
| `simulate_action` | `userId`, replicated remote `path` and optional `args` array. Fires an event or invokes a function. |
| `advance_time` | `seconds` of virtual time. Background tasks stay paused between commands. |
| `configure_datastore` | Optional `errorRate`, `latencyMs`, `outage`, `budget`. See [fault testing](guide.md#datastore-fault-testing). |
| `set_capture` | `mode` is `off`, `replay` or `render`. [Record a session](#record-a-session). |
| `take_screenshot` | Draws what a player sees, the world with their interface over it, and returns it as a PNG image. Optional `userId`, `scale`, `world`, which is false for the interface alone, `interface`, which is false for the world alone, `core`, which is false to leave out Roblox's own interface, and `path`, a file name in the directory given with `mcp --screenshots DIR`. [What is drawn](guide.md#screenshots). |
| `record_sound` | Advances virtual time by `seconds`, 0.1 to 60, and records what a player hears meanwhile. Returns its `loudness` in dB, 0 being the loudest and -120 silence, and `perSecond`, the same for each second. Optional `userId`, `audio`, which when true returns the sound as a WAV file, and `path`, a file name in the directory given with `mcp --recordings DIR`. [What is heard](guide.md#sound). |
| `get_errors` | Up to 32 recent failed simulation actions. |
| `snapshot_state` | A new snapshot `name`. |
| `restore_state` | Existing snapshot `name`. Replays that branch. |

## Lifecycle and limits

Each agent should launch its own stdio connection for concurrent work. Requests on one connection run sequentially. Up to eight sessions can be held per connection, each backed by a separate process. The eight shared worker slots are held only during active work. The default worker command timeout is 120 wall seconds. Set `--timeout` when launching the server to change it. Closing stdin ends the connection and cleans up its workers.

Scripts and LocalScripts start explicitly. Server changes sync to active clients after each command. The session retains its original place, simulation seed and initial timestamp. Use a new session to pick up source edits.

Snapshots are in-memory replay points. The server rebuilds state from the successful commands and checks their reported outputs against the journal. A divergent replay fails and leaves a healthy current session intact. After a failed or timed-out command the next simulation action rebuilds the last committed state. Avoid nondeterministic logs, external time or unsorted table traversal when replay matters. Replay checks outputs and cannot prove equality of unobserved internal state.

Each session allows 16 named snapshots and 1,024 committed simulation steps per branch. Commands accept up to 64 KiB of Luau. Logs are capped at 16 KiB per action and worker replies at 128 KiB. Keep results small. Start a fresh session before a long replay exceeds the timeout.

## Record a session

Start with `rbx-headless mcp --empty --capture-dir ./clips --fps 30` or supply a project. The output directory enables the tool. Every session still starts with recording off. Without a configured directory, requests to start recording fail.

| Tool | Example arguments |
| --- | --- |
| `set_capture` | `{"session":"server-1","mode":"replay"}` |
| `execute_luau` | `{"session":"server-1","code":"_G.p = Instance.new('Part') _G.p.Parent = workspace task.wait(1)"}` |
| `set_capture` | `{"session":"server-1","mode":"render"}` |
| `execute_luau` | `{"session":"server-1","code":"for i=1,60 do _G.p.CFrame=CFrame.Angles(0,i/20,0) task.wait(1/30) end"}` |
| `set_capture` | `{"session":"server-1","mode":"off"}` |

Switching modes or calling `stop_server` finalizes the active recording. Read `saved.path`, `saved.mode` and `saved.frames` from that response. Repeating the current mode leaves the recording intact. Always finish before disconnecting. Abrupt disconnects discard active files.

Capture controls stay out of the command journal. Turn recording off before restoring a snapshot. A failed simulation command stops recording and reports the path if the worker finished the file. A timeout can discard an unfinished recording. See [test replays and video](capture.md) for prerequisites and limits.
