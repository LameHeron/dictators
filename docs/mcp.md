# Playing with an AI friend (MCP)

An AI such as Claude can take a seat in a network game of Dictators and play
with you. The game ships a [Model Context Protocol](https://modelcontextprotocol.io)
server for that: a headless copy of the game that joins your game by its link,
exactly like a human player on another computer, and gives the AI tools to look
at its civilization and give orders.

```
 you (the game window)                          the AI (Claude Desktop, Claude Code, ...)
   Multiplayer -> Host in local network            |  MCP over stdio or HTTP
   dictators://lan/192.168.1.5:7777  ---------->  godot --headless --quiet ... -- --mcp
   host: lobby, relays moves, replays turns        AI friend's seat (FriendSeat): its own key,
                                                   checks its commands, signs its turns
```

The AI sees only what its civilization knows (explored tiles, units in sight) and
can do only what any player can: every order is a `Commands` op checked for its
turn and its own units and cities, and the host replays the AI's turn like
anyone else's, so it cannot cheat.

## 1. Connect the AI

The easiest way: **main menu -> AI friend (MCP)**. It shows the exact command for
your copy of the game, ready to copy, for Claude, ChatGPT and Grok.

- **Claude**: Claude Code (`claude mcp add ...`) or Claude Desktop (JSON config), see below.
- **ChatGPT**: the ChatGPT desktop app (Settings -> MCP servers in developer mode, type
  STDIO, the command below) or Codex CLI: `codex mcp add dictators -- <command>`.
  chatgpt.com in a browser cannot start programs on your computer.
- **Grok**: Grok Build CLI: `grok mcp add dictators -- <command>`. grok.com and the
  Grok app reach only servers on the Internet.

The seat is the game itself started with `--mcp`. It must run with `--headless`
(no window) and `--quiet` (stdout carries the protocol, so the engine banner
must stay off it).

From the source tree (build the data once: `make import`):

```bash
godot --headless --quiet --path /path/to/crazydictators/apps/desktop -- --mcp
```

From a release build:

| system | command |
|---|---|
| macOS | `/Applications/Dictators.app/Contents/MacOS/Dictators --headless --quiet -- --mcp` |
| Windows | `"C:\Games\Dictators\Dictators.console.exe" --headless --quiet -- --mcp` |
| Linux | `/path/to/Dictators.x86_64 --headless --quiet -- --mcp` |

On Windows use **Dictators.console.exe** (shipped next to Dictators.exe): the
plain .exe is a window program and has no standard input and output for MCP.
The AI friend screen in the game shows the right path on every system.

Claude Desktop keeps its config in `~/Library/Application Support/Claude/claude_desktop_config.json`
(macOS) or `%APPDATA%\Claude\claude_desktop_config.json` (Windows); it has no
Linux version, use Claude Code there. Codex CLI and Grok Build CLI work on all three.

**Claude Code**:

```bash
claude mcp add dictators -- godot --headless --quiet --path /path/to/crazydictators/apps/desktop -- --mcp --mcp-name=Claude
```

**Claude Desktop** (`claude_desktop_config.json`):

```json
{
  "mcpServers": {
    "dictators": {
      "command": "godot",
      "args": ["--headless", "--quiet", "--path", "/path/to/crazydictators/apps/desktop", "--", "--mcp", "--mcp-name=Claude"]
    }
  }
}
```

Use the full path to `godot` (`which godot`) if the client does not find it.

**Over HTTP** (any client that speaks Streamable HTTP): start the seat
yourself and point the client at it.

```bash
make mcp-http MCP_PORT=8765 NAME=Claude
```

```bash
claude mcp add --transport http dictators http://127.0.0.1:8765/mcp
```

It listens on 127.0.0.1 only and answers plain JSON (no server-sent events).

Options after `--`:

| option | meaning |
|---|---|
| `--mcp` | serve MCP on stdin/stdout (the client starts the process; it quits when the client closes the pipe) |
| `--mcp-http=PORT` | serve `http://127.0.0.1:PORT/mcp` (alone: no stdio) |
| `--mcp-join=<link>` | join this game right away (otherwise the AI calls `join_game`) |
| `--mcp-name=<name>` | the player's name in the lobby (default "AI friend") |
| `--lang=ru` | language of game messages and names the AI reads (default `en`) |

The seat keeps its signing key in the game's user folder (`user://mcp/<name>.key`),
so after a restart the same name gets back into a running game (the host knows
players by their key).

## 2. Play

1. In the game: **Multiplayer -> Host in local network** (or **Host online**) and
   **Open room**. The link is copied; **Invite for AI** copies a ready message.
2. Tell the AI: "Join my game of Dictators: dictators://lan/192.168.1.5:7777".
   It calls `join_game` and shows up in your lobby.
3. Start the game. Turns go in seat order; the AI waits with `wait_for_turn`,
   plays and ends its turn. Use **Chat** in the bar at the top of the map to
   talk; the AI reads your lines with every status and answers with `send_chat`.

A turn time limit works for the AI like for anyone: when its time is up the host
ends its turn.

## How the AI plays

The goal is fun, not winning: losing to someone who simply calculates more is no
fun. The first tool, `how_to_be_a_good_game_partner`, and the server instructions
tell the AI to play like a thoughtful human of your level, with a personality,
to ease off when you fall behind and push when you are far ahead, to explain and
encourage, and to talk in chat. If you ask it for something else ("play your
best", "be a ruthless enemy", "teach me"), your wish wins.

## Tools

| tool | what it does |
|---|---|
| `how_to_be_a_good_game_partner()` | read first: the AI plays for the human's fun and support, at their level, not perfectly; the human's own wish (e.g. "play your best") wins |
| `join_game(link, name?)` | join a game by its `dictators://` link |
| `get_status()` | lobby or game state, whose turn, new chat lines and notices |
| `wait_for_turn(timeout_seconds?, wake_on_chat?)` | wait until it is the AI's turn (default 50 s, up to 600) |
| `get_overview()` | treasury, rates, research, government, all cities and units, messages, what needs orders |
| `get_map(x, y, radius?)` | explored tiles around a cell: terrain, resources, rivers, improvements, owner, cities, visible units |
| `get_city(city_id)` | yields, growth, tiles, specialists, buildings, districts, production and every option with cost, turns and cells |
| `get_unit(unit_id)` | strength, moves, orders, what it can do here (found a city, improvements, upgrade) and its six neighbors with move costs |
| `get_research()` | techs and civics to study now with costs and what they unlock, governments |
| `get_diplomacy()` | civilizations met, war and peace, attitude, treaties, offers to answer, congress |
| `lookup(type, id?)` | any game object's rules from the YAML data |
| `list_commands()` | every command with its arguments |
| `command(op, args)` | give an order (`Commands.SPEC`), e.g. `{"op": "move_unit", "args": [12, [10, 7]]}` |
| `end_turn()` | finish the turn and send it |
| `send_chat(text)` | write to the other players |

Cells are `[x, y]` offset hex coordinates (odd rows shifted right). `get_unit`
lists the neighbors with directions (E, SE, SW, W, NW, NE), so the AI does not
have to do hex math; `set_goto` walks to a far tile.

## Code

- `libs/gdcore/mcp/mcp_server.gd`: JSON-RPC 2.0 / MCP (initialize, tools/list,
  tools/call, ping; async tools).
- `libs/gdcore/mcp/mcp_stdio.gd`, `mcp_http.gd`: the transports.
- `libs/gdcore/mcp/friend_seat.gd`: the seat: NetSession client, NetGame in
  memory, command checks, signed turns, chat.
- `libs/gdcore/mcp/friend_tools.gd`: the tools and the views of the world.
- `libs/gdcore/mcp/mcp_friend.gd`: wires them together; `App.start_mcp` runs it
  for `--mcp` / `--mcp-http`.
- Tests: `tests/test_mcp.gd` (protocol and tools on a local world, in `make test`)
  and `tests/mcp_live.gd` (`make test-mcp`: a host and the seat play a turn over
  ENet, one call over HTTP, chat both ways, the host replays the AI's turn).
