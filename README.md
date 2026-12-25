![rbx-headless by Intelfy](docs/banner.svg)

**[v0.6.1](CHANGELOG.md)** · [CI runs](https://github.com/Intelfy-Co/rbx-headless/actions/workflows/ci.yml) · [MIT](LICENSE)

**Run Roblox Luau tests from your terminal without opening Studio.** Test a purchase from 100 simulated clients, force a save to fail, or let a coding agent inspect a running session. Each test gets a fresh process, Luau VM, and in-memory DataStore.

[Quick start](#quick-start) · [CLI and Luau API](docs/guide.md) · [Parity with Roblox](docs/parity.md) · [What still differs](docs/differences.md) · [MCP setup](docs/mcp.md) · [Benchmarks](benchmarks/README.md) · [Contributing](CONTRIBUTING.md)

## Quick start

Install [stable Rust](https://rustup.rs/) and a C++ toolchain. On macOS use Xcode Command Line Tools, on Ubuntu use `build-essential`, and on Windows use Visual Studio Build Tools with the C++ workload.

Clone the repository with Git. If you have a checkout already, start at the Cargo command from its root.

```sh
git clone https://github.com/Intelfy-Co/rbx-headless.git
cd rbx-headless
cargo install --locked --path .
rbx-headless --version
rbx-headless --empty --clients 4 -e "assert(#game.Players:GetPlayers() == 4)"
```

A successful smoke test ends with `1/1 passed`. The binary embeds Luau and the [Lune Roblox data model](https://github.com/lune-org/lune). No Roblox login or Studio installation is required.

### Play a saved place

Save a local copy from Studio. In its folder, run this command against a trusted game.

```sh
rbx-headless --play "My Game.rbxl" --players 2 --json
```

For a single .rbxl or .rbxlx file, or a Rojo project directory, use `rbx-headless --play --players 2 --json` in that directory. No plugin or test harness is needed for startup. The server runs first, then players join and client scripts start in separate environments. Add `--server-only` to isolate the server. Use `--strict` to fail on recorded limitations, warnings and unresolved child waits.

[Play guide and troubleshooting](docs/play.md) · [Working multiplayer example](examples/play) · [One-call MCP startup](docs/mcp.md#play-a-game)

A startup pass means the simulation reached its time limit without an uncaught error. Review `simulation.limits` and check game-specific behavior with assertions. The local simulator approximates engine APIs. It cannot validate every Studio project or supply missing cloud assets.

### Run the examples

```sh
rbx-headless --empty --clients 100 examples/multiplayer.test.luau
rbx-headless --empty examples/datastore.test.luau
rbx-headless --empty examples/navigation.test.luau
rbx-headless --empty examples/jump.test.luau
```

The [multiplayer test](examples/multiplayer.test.luau) checks that each player receives a private inventory update and a shared broadcast. The [save test](examples/datastore.test.luau) verifies that a balance survives an outage, failed updates, and throttling. A virtual clock lets a minute of retry logic run without a minute of waiting.

The [navigation example](examples/navigation.test.luau) walks a simulated character around a wall. The [jump example](examples/jump.test.luau) follows a path onto a raised platform and verifies the landing. See the [simulation limits](docs/simulation.md) before relying on routes in a live game.

### Load a Rojo project

Install [Rojo](https://github.com/rojo-rbx/rojo/releases) on your PATH for project builds. The included [shop](examples/shop) has a shared catalog, server script, and checkout test.

```sh
rbx-headless -p examples/shop/default.project.json --check
rbx-headless -p examples/shop/default.project.json --clients 4 examples/shop/checkout.test.luau
```

Each customer starts with 10 coins, buys an apple for 4, then tries to buy an 8-coin melon. The test fails if the second purchase succeeds or changes the balance.

## Run server scripts and movement tests

From a trusted game checkout with a default Rojo project, boot the server, run 60 virtual seconds and fail on warnings.

```sh
rbx-headless --boot --players 1 --duration 60 --timeout 90 --fail-on-warn --json
```

Read the simulation summary before relying on a passing startup test. Add assertions for the behavior your game needs.

## Add a test to your game

Save this as `tests/headless/save.test.luau` in your game checkout.

```luau
local store = game:GetService("DataStoreService"):GetDataStore("Profiles")
store:SetAsync("player-1", { coins = 10 })
headless.datastore.failNext("SetAsync")

local saved = pcall(function()
    store:SetAsync("player-1", { coins = 0 })
end)

assert(not saved, "the simulated failure never happened")
assert(store:GetAsync("player-1").coins == 10, "failed write changed the save")
```

From the game directory, run the suite or repeat it with different seeds.

```sh
rbx-headless
rbx-headless --jobs 8 --repeat 16 --seed 42 --json
```

The CLI builds `default.project.json` once per invocation if present. Pass `-p path/to/game.rbxl` or `-p path/to/game.rbxlx` to reuse a local place, or `--empty` to skip the build. A failing test exits with code 1. [See discovery rules, timeouts, and JSON reports](docs/guide.md).

## Record actual gameplay

On macOS and Windows, opt in to a separate Studio Play session. This records only the game viewport using ScreenCaptureKit or Windows Graphics Capture. Studio can appear on screen. The default test command stays headless.

```sh
rbx-headless native -p examples/native/default.project.json --seconds 5 --timeout 60 -o demo.mp4
```

See [native recording setup](docs/native.md) for permissions and prerequisites.

## Record a replay or video

Capture starts **off**. Record the scene for later or render a windowless MP4 while the test runs. The renderer draws simplified 3D server geometry. Video requires FFmpeg with libx264.

```sh
rbx-headless --empty --capture replay examples/conveyor.test.luau
rbx-headless --empty --capture render examples/conveyor.test.luau
```

[Export a replay, change the camera and see the limits](docs/capture.md).

## For coding agents

The [rbx-headless skill](skills/rbx-headless/SKILL.md) keeps capture off unless requested. Copy `skills/rbx-headless` to `~/.codex/skills/rbx-headless` or `$HOME\.codex\skills\rbx-headless` in PowerShell. Start a fresh chat and use `$rbx-headless`. With Python 3.9+ and authenticated GitHub CLI access, the skill checks the main branch once per task and asks before installing changes. Offline tests continue without the check. The CLI itself never checks for updates.

For persistent sessions, [set_capture](docs/mcp.md#record-a-session) can switch between off, replay and render.

Run `rbx-headless mcp --empty` through an MCP client, or replace `--empty` with `--project /absolute/path/to/default.project.json`. The local stdio server exposes 18 tools. An agent can join players, run Luau as one client, look at a player's interface, simulate a remote call, then restore a snapshot and try a different outcome. [Configure an agent and try a session](docs/mcp.md).

## Performance

In [five paired launches with v0.2.0](benchmarks/README.md) on an Apple M4 Pro, the same 42 logic checks returned a passing result in a median **34 ms** with rbx-headless and **2.80 s** with Studio. The advantage comes from avoiding editor startup. In an already loaded session, Studio ran each pass faster.

## What the simulator covers

| Use rbx-headless for | Verify in the Roblox engine |
| --- | --- |
| Module logic, server rules, save retries | Live service quotas, real purchases and persistence |
| Player joins, remote calls, client-specific state | Full replication, streaming and network timing |
| Scheduled tasks, movement, obstacle queries and route tests | Exact physics, native rendering and device input |

Use `--play` for the player lifecycle, `--boot` for the older server-only startup order or start scripts explicitly. Clients share a virtual clock and run cooperatively inside a test worker. Separate workers run in parallel. Test projects and agent commands must be trusted. [Read the runtime limits](docs/guide.md#runtime-behavior).

## License

[MIT](LICENSE) © Intelfy. This independent project is unaffiliated with Roblox Corporation. Third-party components retain their respective licenses.
