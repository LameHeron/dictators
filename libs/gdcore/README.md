# gdcore

Shared Godot library for the game and the tools. Projects in `apps/` include it
through the symlink `addons/gdcore -> ../../../libs/gdcore`.

| Folder   | Contents |
|----------|----------|
| `core/`  | Game state and rules, no scene dependencies: `World` (all commands, turns, save/load), `Player`, `Unit`, `City`, `Economy` (yields, districts, specialists, happiness, growth), `Modifiers` (effect engine), `Combat`, `Pathfinder`. |
| `ai/`    | `AIPlayer`: heuristic computer player. |
| `data/`  | `GameData` (registry by id, rules, UI strings) and the `DataService` autoload (`Data`: loading, hot reload, localization). |
| `map/`   | `Hex` (pointy-top odd-r coordinates), `HexMap`, `MapGenerator`, `MapIO` (YAML writer). |
| `net/`   | Network games: `Commands` (the deterministic command layer; the UI changes the world through `world.cmd`, a `WorldCommands`), `TurnPackage` (signed, compressed turn files), `NetGame` (seats, keys, the turn chain, time limits), `NetLinks` (join links, mail), `NetLink` (WebRTC/ENet transport), `NetSession` (lobby and live play), `SignalingServer`. |
| `mcp/`   | The AI friend's seat (see `docs/mcp.md`): `McpServer` (MCP / JSON-RPC 2.0), `McpStdio` and `McpHttp` (transports), `FriendSeat` (a network seat played from outside), `FriendTools` (the MCP tools and world views), `McpFriend` (wires them; `--mcp`). |
| `audio/` | `FmSynth` (two-operator FM, AdLib style) and the `SoundPlayer` autoload (`Sfx`). |
| `ui/`    | `MapRenderer`, `MapCamera`, `Minimap`, `TreeView`, `TileArt` (terrain tiles: sprites or procedural pixel art), `SpriteBank` (cached sprite lookup), `UiKit`. |
| `tests/` | `test_*.gd`, the runner and `sim.gd` (all-AI game statistics). |

Rules: `core/` never touches nodes; every balance number comes from
`assets/objects/` and `assets/config/`; static typing is mandatory (untyped declarations are errors).
