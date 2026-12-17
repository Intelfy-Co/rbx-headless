# Contributing

A useful issue includes a small Luau example, the exact command, expected and observed behavior, your OS, and the output of `rbx-headless --version`. For project builds, include `rojo --version` and a minimal project tree. Use synthetic data and remove private paths, account identifiers, and credentials.

## Build locally

Install stable Rust with rustfmt, a C++ toolchain and Rojo 7.7.1. From the repository root, run the following commands.

```sh
cargo fmt --check
cargo test --release --locked --workspace
python3 -B -m unittest discover -s tests -p "test_*.py"
cargo run --release --locked -- --empty --clients 4 examples/multiplayer.test.luau
```

The Rust tests execute the CLI, compile a temporary place, and exchange JSON-RPC messages with a real worker over stdio. Studio and a Roblox account are unnecessary.

## Code map

| Area | Files |
| --- | --- |
| Options, discovery, scheduling and timeouts | `src/main.rs`, `src/supervisor.rs` |
| Luau VM, place loading and bindings | `src/runtime.rs` |
| Modules, time, clients and storage | `src/server.luau`, `src/scheduler.luau`, `src/clients.luau`, `src/datastore.luau` |
| Spatial queries, character motion and navigation | `src/physics.rs`, `src/physics.luau`, `tests/physics.rs` |
| MCP transport, sessions and dispatch | `src/mcp.rs`, `src/mcp/session.rs`, `src/agent.luau` |

## Pull requests

Add a regression test for each behavior change. Cover success and failure when adding a simulated API, including how state crosses client or process boundaries. Keep examples self-contained and update the relevant guide. Keep diagnostic output off MCP stdout. If the change adds or removes a Roblox API, run `UPDATE_PARITY=1 cargo test --release --test parity` to refresh [the parity report](docs/parity.md), and update its system table when a system's behavior changes. Run the tests above and report any checks you could not run.

The project uses the [MIT license](LICENSE). Only contribute code and fixtures you can share under that license.
