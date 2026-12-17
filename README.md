# Dictators

[![Play on LaunchPlay](https://raw.githubusercontent.com/criticmind/launchplay/main/docs/badges/play.svg)](https://criticmind.github.io/launchplay/open/?url=LameHeron/dictators/launchplay)
[![Install LaunchPlay](https://raw.githubusercontent.com/criticmind/launchplay/main/docs/badges/install.svg)](https://github.com/criticmind/launchplay/releases/latest)

A turn-based strategy game in the spirit of Civilization 1 (look, feel and most
rules) extended with ideas from modern 4X games: cities that grow over many tiles
with specialized districts, specialists, a tech tree, a civics tree, governments,
religion and culture. Hex map, Godot 4.7, everything data-driven in YAML.

![The map in the ancient era](docs/screenshots/map.png)

## Screenshots

| | |
|---|---|
| ![Main menu](docs/screenshots/menu.png) | ![New game on the Earth map](docs/screenshots/new_game.png) |
| Main menu | New game: random maps or the real Earth |
| ![City screen](docs/screenshots/city.png) | ![Technology tree](docs/screenshots/techs.png) |
| City screen: tiles, yields, specialists, production | Technology tree with the science advisor |
| ![Diplomacy](docs/screenshots/diplomacy.png) | ![Infopedia](docs/screenshots/infopedia.png) |
| Diplomacy with rival leaders | Infopedia: every unit, building and rule |

Screenshots come from the smoke tour in English:
`godot --path apps/desktop -- --lang=en --smoke=<dir>` (`--lang` sets the
language for that run only).

## Layout

```
assets/objects/     one folder per game object: <type>/<id>/ with info.yaml, sprites,
                    description.md and sounds/ (types: terrain, features, resources,
                    improvements, units, civilizations, techs, civics, governments,
                    districts, buildings, specialists, beliefs)
assets/config/      rules.yaml (every global balance number), strings.yaml (UI text, en/ru)
assets/schemas/     JSON Schema for every object type, config file, sound, map, generator preset
assets/sounds/      FM instruments and shared sounds (AdLib style), synthesized at runtime
assets/build/       JSON built by tools/build_data (not committed)
maps/scenarios/     hand-made maps (YAML), e.g. four_kingdoms.yaml
maps/generators/    map generator presets: continents, archipelago, pangaea
maps/tests/         small maps for tests
maps/earth/         the Earth in three sizes, built from real geodata by tools/gen_earth
libs/gdcore/        shared Godot addon: rules engine, AI, maps, sound, UI widgets, tests
tools/              build_data (YAML -> validation -> JSON), gen_sprites.py, run_tests.sh, build_release.sh
apps/desktop/       the game (Godot project)
apps/mapeditor/     the map editor (Godot project)
```

`libs/gdcore`, `assets` and `maps` are symlinked into each project under `apps/`
(`addons/gdcore`, `assets`, `maps`), so Godot sees them as `res://...`.

## Requirements

- macOS, Godot 4.7.x (`brew install --cask godot`)
- Python 3.10+ (dependencies install themselves into `tools/.venv` on first run)

## Run

The root `Makefile` wraps the common commands (`make help` lists them all):

```bash
make run          # build data and run the game
make mapeditor    # run the map editor
make edit         # open the game in the Godot editor (edit-mapeditor for the editor)
make run-map MAP=scenarios/four_kingdoms.yaml
make test         # tests headless (FILTER=name to narrow)
make build        # release .app and .dmg in build/ (build-fast skips tests)
make build-all    # tests once, then macOS, Windows and Linux builds
make build-windows  # or build-macos / build-linux: one platform, no tests
make clean        # remove build/ and generated data (clean-all also caches and venv)
```

Set `GODOT=/path/to/godot` if `godot` is not on your PATH. The same steps by hand:

```bash
tools/build_data
```

```bash
godot --path apps/desktop
```

```bash
godot --path apps/mapeditor
```

Open in the Godot editor with `godot -e --path apps/desktop`. Start the game directly
on a map with `godot --path apps/desktop -- --map=scenarios/four_kingdoms.yaml`.

### Release builds on GitHub

`.github/workflows/release.yml` builds the game for all three platforms on GitHub Actions:

- Push a tag such as `v0.2.0` (`git tag v0.2.0 && git push origin v0.2.0`): the tests run,
  the game is exported with version 0.2.0 and a GitHub Release is created with
  `Dictators-0.2.0.dmg`, `Dictators-0.2.0-macos-universal.zip`, `Dictators-0.2.0-windows-x86_64.zip` and
  `Dictators-0.2.0-linux-x86_64.tar.gz`. A tag with a dash (`v0.3.0-beta1`) makes a pre-release.
- Actions > Release > Run workflow: the same builds without a release; the files are in
  the run's artifacts. An optional version and "skip the tests" can be set there.

Windows and Linux are exported on Ubuntu, macOS on a macOS runner (ad-hoc codesign and
`hdiutil` for the .dmg). The macOS build is not notarized, so on first launch macOS asks
to open it with right-click > Open. `tools/ci_setup_godot.sh` installs Godot and only the
needed export templates; `tools/set_version.sh` writes the tag's version into the project.

## Playing

- Left click: select a unit, open a city. Right click: move or set a route.
- Hex moves from the keyboard: `Q` (NW), `E` (NE), `A` (W), `D` (E), `Z` (SW), `C` (SE), or the numpad 7 9 4 6 1 3.
- `Space` skip, `F` fortify, `S` sentry, `B` found a city, `R`/`I`/`M` road (or its upgrade), irrigation, mine, `G` bridge,
  `N` next unit, `H` center on the unit, `U` upgrade the unit, `Enter` end turn, `Esc` menu, `F3` oil and gas,
  `F5` reload data, `F6` quick save.
- `1`–`6` switch the map display mode (also the buttons above the minimap).
- `F1` opens the **Infopedia** over any screen (also in the game menu and the main menu):
  every unit, building, wonder, district, improvement, terrain, resource, technology,
  civic, government, era, belief, great person and civilization, plus articles on the
  rules (`assets/config/pedia.yaml`). Pages are generated from the YAML in
  `assets/objects` (`libs/gdcore/core/infopedia.gd`): numbers, effects and links both
  ways (what it needs, what needs it), so a new object or type shows up by itself.
  Right-click an item in the city screen or a tree, or click the unit portrait, to
  open its page; `Alt+←/→` go back and forward, the search box finds by name.
- The minimap and the map modes sit in the bottom-left corner. The round button in
  the bottom-right corner shows what still needs you (a unit with moves, with the
  number waiting; a city without production; research to choose) and goes there;
  when nothing is left it turns into a green hourglass that ends the turn. `Enter`
  presses it, `Shift+Enter` ends the turn anyway.
- Arrow keys, middle mouse drag or the trackpad pan the map; the wheel or pinch zooms.

Cities take the tile they are founded on and grow over neighbouring tiles with
districts (campus, industrial zone, commercial hub, holy site, theater, encampment,
harbor, residential quarter). Each district has adjacency bonuses and specialist
slots; buildings go into their district. The city screen shows a top-down view of
the city, worked tiles, specialists, production and a breakdown of every number.

### Multiplayer

Main menu -> Multiplayer. Two ways to play with friends, both built on the same
deterministic command layer (`libs/gdcore/net`):

- **Play by email.** The host enters every player's address, comma separated, in
  turn order, picks the time for a turn (none by default) and then the map and
  civilization. Every finished turn is a `.cdturn` file (also copied as text) for
  all players, sent with one subject so the whole game is one mail thread.
  Players open it with "Open turn file", "Paste turn from mail" or by dropping
  the file on the game window. When a player's time runs out, anyone may skip
  their turn.
- **Direct play by link.** The host opens a room and shares one link
  (`dictators://join/<ROOM>?srv=...`) with everybody; the players' computers
  then connect directly with WebRTC (STUN for NAT; TURN can be added). The host
  relays every move to all, so the others watch moves as they happen; a player
  whose time is up ends their turn automatically. In a local network "Host in
  local network" uses ENet and a `dictators://lan/<ip>:<port>` link, no
  server needed. WebRTC on desktop needs the extension: `make webrtc`. The
  signaling server for the Internet is a Cloudflare Worker: `make deploy-signaling`
  (see `tools/signaling/README.md`); `make signaling` runs a local one.

A turn is a list of commands (`Commands`) plus the world after it, signed with the
player's own key (keys are learned on first sight). A receiving computer checks
the signature, that the turn follows the last one and was made by the player
whose turn it was, then replays the commands and the computer players' moves and
compares the result: the game logic uses only the world's seeded random
generator, so replays match exactly.

In direct play the **Chat** button in the bar above the map opens a chat with
the other players.

### Playing with an AI friend (MCP)

An AI (Claude or any [MCP](https://modelcontextprotocol.io) client) can take a seat
in a direct-play game: the game started with `--headless --quiet -- --mcp` is an
MCP server that joins your game by its link like a human player and gives the AI
tools to see its civilization (only what it knows), give orders, end turns and
chat. Host a game, press **Invite for AI**, paste the message to the AI.

```bash
claude mcp add dictators -- godot --headless --quiet --path "$PWD/apps/desktop" -- --mcp --mcp-name=Claude
```

Setup for Claude Desktop, HTTP and the full list of tools: [docs/mcp.md](docs/mcp.md).

### Oil, gas and pipelines

Workers lay oil pipelines (Refining) and gas pipelines (Combustion) like roads;
both kinds may share a tile. A deposit with a pipe of its kind on it feeds every
city next to the network: each unit of oil gives a city +2 production, each unit
of gas +2 energy. With Offshore Engineering a Pipe-laying ship lays subsea pipes
on shallow water (iron and gold per segment). Oil terminals and LNG terminals in
a Harbor link the city's network by sea to every other terminal of the kind.

The energy screen (`F3`, or the barrel icon in the top bar) shows oil, gas and
electricity of your cities and the supply contracts with other civilizations: sell or buy the
units that can reach them, change the price (the partner must agree), cut a supply
off and resume it, or cancel a contract. A war cuts all contracts between the two.
Power plants stand on map tiles: wind farms and solar plants share a field with a
farm or mine for -1 food, a tidal plant is built from a Pipe-laying ship in a shallow
bay, a nuclear station takes a whole tile (uranium, 150 gold). A plant feeds the city
on whose land it stands; anywhere else, or to share energy between cities, connect it
with power lines (Electricity): every grid shares its plants' energy among the owner's
cities on it, first where energy is short (`core/power_grid.gd`).
Any military unit can blow up the pipes or power lines it stands on; in peace that is sabotage,
and the victims may find out who did it. Rules: `core/pipelines.gd`, `pipelines:`
in `rules.yaml`.

### Microchips

Some resources are made, not found. Semiconductors reveal quartz and allow the
Silicon Wafer Plant (quartz -> silicon wafers); Integrated Circuits (needed for
Computers and Combined Arms) allow the Microchip Fab (wafers -> microchips). Both
plants stand in the Industrial Zone, work while their owner holds the input (own
land, own plants, deals or pipelines) and make twice as much in a powered city.
Microchips then act like iron or oil: modern armor, drones, robots, ballistic
missiles, ICBMs, stealth bombers, the Internet, the space projects and other late
wonders need them; solar panels need wafers. Both can be traded in deals; the trade
screen shows how much you make. Rules: `core/industry.gd`, `industry:` in `rules.yaml`.

Victory (`core/victory.gd`, `victory:` in `rules.yaml`) comes in five kinds, plus the
highest score at the last turn:

- **Conquest**: the last civilization standing.
- **Science** in three projects built in a spaceport: Satellite Launch, Moon Landing,
  Mars Colony (each needs the one before).
- **Culture**: from the Atomic Era, your total tourism exceeds every rival's total culture.
- **Religion**: your religion is followed by most cities of every civilization.
- **Diplomacy**: 10 points in the World Congress (sessions every 20 turns).

Culture, religion and diplomacy count from turn 150. The end screen shows the
ranking, a chart of every civilization's score over the game and the history of
the game (eras, wonders, wars, great people, discoveries, projects, nuclear strikes,
the rising sea).

### The Earth map

**Earth** on the new game screen is the real world in three sizes: medium
(100×60), large (140×84) and very large (200×120), all wrapping east-west.
`tools/gen_earth` builds `maps/earth/<size>.yaml` from open geodata (downloaded
once into `tools/.cache/earth`, not committed):

- relief and sea depth: ETOPO1 (NOAA, public domain) via the CoastWatch ERDDAP server;
- coastlines, lakes and rivers: Natural Earth 1:10m (public domain);
- climate: University of Delaware air temperature and precipitation v5.01, monthly
  normals 1981-2010 (data provided by the NOAA PSL, Boulder, Colorado, USA, from
  their website at https://psl.noaa.gov).

Each hex gets its land share, elevation percentiles, sea depth and twelve monthly
temperature and precipitation means. The Köppen climate class and an aridity
index pick the base terrain (smooth noise decides where forests stand inside a
climate), relief makes hills, mountains and snow peaks (only on steep ranges, so
Tibet stays passable), and the real annual temperature and humidity become the
map's base climate, so the climate zones are the real ones. Rivers follow the
Natural Earth river lines downhill to their real mouths.

`tools/earth/earth.yaml` holds the curated facts: straits that must stay open
(Gibraltar, Bosporus, Dover, Malacca ...), isthmuses and island spines that must
survive the coarse grid (Panama, Suez, Honshu, Italy ...), natural wonders at
their real places, active volcanoes, oases, wetlands, deltas, deposits and crops
by real region (Persian Gulf oil, Witwatersrand gold, Moluccan spices ...; regions
without a fitting tile get one adjusted), common resources spread by a fixed
chance, and the start of every civilization where its state formed (Memphis,
Athens, Luoyang, Rome, Tenochtitlan, Paris ...) with historical fallbacks used
when a smaller map is too crowded. Rivals are taken from the civilizations with a
start, in random order. The output is deterministic; edit the YAML in the map
editor or, better, change earth.yaml and run `tools/gen_earth [--sizes medium] [--preview]`.

### Eras, calendar, speed and difficulty

History runs through nine eras (`assets/objects/eras`): Ancient, Classical, Middle
Ages, Renaissance, Industrial, Modern, Atomic, Information and Near Future. Every
tech and civic names its era; the trees are laid out in era blocks. A player enters
an era with its first tech of that era (never going back): the era is shown in the
top bar and a screen announces it with what waits in it and which rivals are
already there.

The calendar (`calendar:` in `rules.yaml`) runs from 4000 BC to 2100 AD over 500
turns at standard speed, slowing down like Civ 1. The new game screen picks:

- **Game speed** (`speeds:`): quick 67%, standard, epic 150%, marathon 300%. It
  stretches the calendar and scales science, culture, production and upgrade costs.
- **Difficulty** (`difficulty:`): settler to deity. AI shields, science, gold and
  culture get 70%..150%; on the easiest levels human cities get extra content
  citizens, on the hardest one less.

Units upgrade along their `obsoleted_by` line to the best unit the owner can field
(`U` or the unit panel), on own territory, for 2 gold per shield of cost difference
(at least 20); it takes the unit's turn. The AI upgrades its army when it has gold.

### Wonders, unique units and natural wonders

**Wonders of the world** stand on a tile of their own next to the city, as in
Civilization VII (`tile:` in the wonder's info.yaml: terrain, climate zones, river,
fresh water, coast, border, next to a district). For example the Pyramids need
desert, plains or steppe in the subtropics or tropics, the Oracle hills or mountains,
Machu Picchu a mountain, Himeji Castle and the Parthenon hills, the Colossus, the
Pharos and the Statue of Liberty the sea, Angkor Wat fresh water in the tropics, the
Kola Borehole tundra or taiga in the cold, the Space Elevator the tropics next to a
spaceport. The city screen lists the wonders you know but have no fitting tile for,
with what they need; a wonder's tooltip says where it may stand. Choosing one in the city screen highlights the
fitting tiles; the tile then belongs to the wonder (+2 culture, never worked) and
is drawn with the wonder's picture. 18 wonders for the first five eras: Pyramids,
Stonehenge, Great Ziggurat, Hanging Gardens, Colossus, Great Library, Oracle,
Parthenon, Great Wall, Pharos, Hagia Sophia, Angkor Wat, Machu Picchu, Himeji
Castle, Sistine Chapel, Taj Mahal, St. Basil's Cathedral, Porcelain Tower.

**Unique units and abilities.** Each playable civilization has a unique unit that
replaces a common one (`unique_to`, `replaces` in the unit's info.yaml: Roman
praetorians, Greek hoplites, Egyptian war chariots, Chinese chu-ko-nu, Mongol
keshigs, Aztec jaguar warriors, English longbowmen, Russian cossacks) and an
ability (`ability:` with effects in the civilization's info.yaml).

**Natural wonders** (`assets/objects/natural_wonders`, `libs/gdcore/core/natural_wonders.gd`):
Mount Everest, Mount Fuji, the Mariana Trench, the Grand Canyon, Lake Baikal,
Victoria Falls, the Great Barrier Reef, Kilimanjaro, Siwa Oasis, Uluru, the Valley
of Geysers, the Dead Sea and the Amazon. The generator places each on fitting
terrain (size in tiles, terrain, neighbors, coast, river, latitude). Their tiles
cannot be improved or settled (Everest, Kilimanjaro and Uluru cannot be entered),
yield the wonder's own numbers when worked (the Mariana Trench gives science once
deep-sea vehicles come with Computers), feed the land around them, and the first
civilization to see one gets a reward.

### Industry, the modern era and aircraft

- **New units**: engineers (build twice as fast), infantry, tanks (oil, rubber),
  anti-aircraft guns (double defense against aircraft), steam transports, destroyers,
  battleships, submarines, fighters and bombers. Oil and coal are needed by much of
  it; rubber is a new strategic resource.
- **Aircraft** (domain `air`) fly over any terrain one move point a tile, but not
  into volcanic ash. They must end a turn at a base — an own or allied city, an
  airfield (worker improvement, Flight) or a carrier — or burn a turn of fuel
  (`fuel`: fighters 1, bombers 2); out of fuel they crash, and ash over them brings
  them down half the time. Aircraft in flight can only be attacked by interceptors
  (fighters); ground units cannot enter a tile under enemy aircraft. The unit panel
  shows the fuel left. The AI keeps about one plane per two cities, moves bombers to
  the city nearest the front and strikes enemies within half their range.
- **Submarines** are invisible to other players unless one of their units or cities
  is right next to them.
- **Energy.** Buildings and improvements give (`power: +n`) or need (`power: -n`)
  energy in their city; a city with enough energy gets the buildings'
  `effects_powered` (a factory +25% production, a steel mill +20%). A coal power plant
  gives 6 (and heats the land), an oil plant 8, a nuclear plant 12, a fusion plant 20,
  a solar farm 5, a dam 6. A **hydroelectric station** is a district built on a river
  tile (Electricity): 10 clean energy and +2 production. Workers build **wind farms**
  on open land (Renewable Energy): 3 clean energy each and +1 production. The city
  screen shows the balance.
- Earlier power: the **watermill** (The Wheel, only in a city on a river: +2 food,
  +1 production) and the **windmill** (Invention: +1 food, +2 production).
- **Ideologies**: Communism (Class Struggle) and Fascism (Totalitarianism) join the
  governments; governments may require a civic (`requires_civic`).
- New buildings: railway station, hospital, sewer system, stadium, steel mill, coal
  power plant.

### The atomic and information eras

- **New units**: mechanized infantry, modern armor (oil, aluminum), helicopters, jet
  fighters, stealth bombers (cannot be intercepted), carriers (a base for 4 aircraft
  that sail with it), missile cruisers, cruise missiles (strike once), drones (see 3
  tiles). Uranium and aluminum are new strategic resources.
- **Nuclear weapons.** Once anyone finishes the Manhattan Project, civilizations with
  Nuclear Fission and uranium may build nuclear missiles. A strike kills every unit
  within a tile of the target, halves the cities there, burns improvements and leaves
  fallout (no yields for 20 turns, less fertility), adds to global emissions, and
  every other civilization remembers it (attitude −40 for 100 turns).
- **Spaceport** (district, Space Flight): space projects are built there. Satellite
  Launch reveals the whole map. The colony ship is now built in the spaceport.
- **Wonders** of the industrial to information eras, each on its tile: Eiffel Tower,
  Big Ben, Statue of Liberty, Trans-Siberian Railway, Panama Canal, Empire State
  Building, Hoover Dam (12 energy), **Kola Superdeep Borehole** (reveals every
  deposit under your land and brings it within reach), Sydney Opera House, Apollo
  Program, the Internet, the Large Hadron Collider, Burj Khalifa and the ISS.
- **Tourism** (`core/tourism.gd`): wonders (`tourism` on buildings), natural wonders on
  your land, great works, museums and stadiums draw visitors; Radio and the Internet
  multiply it, and so do open borders. Every player keeps running totals of tourism
  and culture (the culture pill's tooltip) for the cultural victory.
- **World Congress** (`core/congress.gd`, `congress:` in `rules.yaml`): founded when
  two civilizations reach the Atomic Era; every 30 turns it votes on two resolutions
  (nuclear weapons ban, climate accord, World Games, arms limitation, free trade,
  science cooperation) that apply to everyone for 30 turns. A vote weighs 1 plus
  allies, trade routes / 3 and cities / 5; voting with the majority earns diplomatic
  points. The congress window opens from Diplomacy and when a session waits for you.

### Missiles, air defense, drones, robots and airborne troops

- **Rocket artillery** (Rocketry): a heavy salvo attack, weak defense.
- **SAM battery** (Rocketry): double defense against aircraft and shoots down half of
  the aircraft and missiles striking its tile or the tiles next to it
  (`units.sam_pct`); stealth bombers slip through.
- **Ballistic missile** (Satellites): one conventional strike up to 30 tiles away.
  **ICBM**: a nuclear missile with a 60-tile range.
- **Missile Defense** (Lasers, a city building): shoots down every nuclear missile
  aimed within 3 tiles of the city.
- **Nuclear submarine** (Nuclear Power): hidden, carries 2 missiles.
- **Strike drone** (Drones), **AI interceptor** (Artificial Intelligence),
  **unmanned tank** (Robotics) and **robot engineer** (Robotics, builds three times
  as fast) lead to the combat robot of the near future.
- **Marines**: attack from ships at full strength; every other land unit storming a
  shore from a ship fights at half strength.
- **Paratroopers** (Advanced Flight): from an own city, right-click any free land up to
  8 tiles away to drop there.

### The near future and climate change

Future technologies bring combat robots, nuclear, solar and fusion power plants
(clean energy), carbon capture (−30% of your emissions), arcologies, flood barriers
and three more wonders (Space Elevator, ITER fusion reactor, Arcology City).

Emissions from industry, mines, farms and felled forests warm the planet
(`heat.warming_per_emission`; forests absorb some; the climate accord halves them).
Warming feeds every tile's temperature, so terrain drifts (tundra greens, steppes
dry into deserts) and, at 1, 2 and 3 °C (`climate_change.sea_steps`), the sea rises:
each unguarded low coastal tile floods with 35% chance (cities lose people instead)
unless its city has a flood barrier (`core/climate_change.gd`).

### Diplomacy

`libs/gdcore/core/diplomacy.gd`, `diplomacy:` in `rules.yaml`. Each civilization has an
attitude toward every other one, made of visible reasons (shown on hover in the
Diplomacy window): war, a shared border, trade routes, the same or another
religion and government, alliances and open borders, fear or contempt of the other's
army, and what it remembers (declared wars, deals, gifts, refused offers).

- **Deals.** The deal table offers gold, technologies, strategic and luxury
  resources (for 30 turns), cities, open borders, an alliance and peace, both ways.
  It shows at once whether the other side would agree. The AI values every item,
  adds its attitude and accepts what is worth it; it also proposes deals to other
  AIs and to you (an offer window at the start of your turn).
- **Open borders.** In peace, military units cannot enter another civilization's
  land without open borders (civilians can).
- **Alliances.** Allies cannot declare war on each other; when someone declares war
  on one of them, the others join the war. A war cancels treaties between the two.

### Great people

`libs/gdcore/core/great_people.gd`, `great_people:` in `rules.yaml`,
`assets/objects/great_people` (38 named people from Imhotep to Alan Turing).
Specialists and districts add points of their kind every turn (scientists and
campuses, engineers and industrial zones, priests and holy sites, artists and
theaters, encampments; generals also earn from won battles). When the points reach
the cost, the next great person of an era you reached is born in the capital; each
next one of a kind costs 60% more. Actions (`Y` or the unit panel): a scientist
makes a breakthrough (science toward the current research), an engineer rushes a
city's production (wonders too), an artist creates a great work (culture and
support), a prophet founds a religion (even without a holy site) or converts a city;
a great general stays with the army and gives units on and next to it +25% strength.
The top bar shows the closest great person; the window lists all kinds.

Tech and civic costs grow by era (`science.era_cost_pct`) so a standard game reaches
the later eras near their years.

### Trade, resources and plantations

Resources are `bonus`, `strategic` or `luxury` (`kind` in the resource's info.yaml;
`libs/gdcore/core/trade.gd`, `trade:` in `rules.yaml`). A player holds a resource when
a tile of its land has it, discovered and extractable.

- **Strategic** resources gate units and buildings (`requires_resource`): no iron, no
  legions or cannons; no horses, no cavalry of any kind; musketeers and cannons need
  niter; ironclads iron and coal; factories coal. The top bar pill and the Trade
  window list what you hold.
- **Luxuries** (gems, gold, furs, salt, marble and ten crops) give every city +1
  content citizen per kind, up to 4.
- **Trade routes.** Caravans (Trade) and trade ships (Navigation) go from their home
  city to another city (the unit panel offers the best one) and open a route there
  (`T`); the unit is used up and a land route lays a road along the way. Both
  cities earn gold every turn (more for distance, a bigger partner, foreign and sea
  routes). A player runs 1 route plus one per city with a marketplace, a harbor or
  a commercial hub. War or a lost city ends a route. A route to a foreign city
  shares the luxuries of both cities. In the Trade map mode routes are dashed lines.
- **Plantations.** Workers plant grapes, olives, bananas, sugar, cotton, tea, coffee
  and cocoa, spices, tobacco or silk where terrain and climate fit and they have a
  seedling (the crop at home or by a trade route). A plantation ripens in 5–10
  turns and then yields the luxury; if the climate drifts out of the crop's range it
  yields half. The generator only places crops where their climate fits.

### Climate

Every tile has a temperature in °C and a humidity 0..100 (`libs/gdcore/core/climate.gd`,
`climate:` in `rules.yaml`). They come from latitude (+30 °C at the equator to −30 °C
at the poles), relief (−6 °C per level: hills, mountains, high peaks), the sea
(coasts are milder and wetter), a warm current on coasts with open sea to the west
at mid latitudes, rivers, and a little noise; then each value is kept inside its
terrain's climate envelope (`climate: {temp, humidity}` in the terrain's info.yaml),
so tundra is never warm and desert never wet. The generator stores the climate in
the map; maps and saves made before get it computed on load.

| Zone | Temperature | Effect |
|---|---|---|
| Polar | below −10 °C | cities need 50% more food to grow |
| Subarctic | −10…+2 °C | cities need 20% more food to grow |
| Temperate | +2…+15 °C | — |
| Subtropical | +15…+22 °C | — |
| Tropical | above +22 °C | size 8+ cities get 1 unhappy citizen from disease until Medicine |

Map mode **Climate** (key `6`, press again to step through its views) shows
temperature (blue to red, with zone boundaries), humidity, soil and fertility; the
tile panel shows temperature, zone and humidity, and in this mode also what the
temperature is made of, the soil, fertility and what the tile is turning into.

### The living map

Terrain is not fixed (`libs/gdcore/core/living_map.gd`, `living_map:` in `rules.yaml`).

- **Soils and fertility.** Every land tile has a soil (`assets/objects/soils`:
  chernozem, loam, clay, sand, rock, volcanic, peat, permafrost) and a fertility
  0..100. Fertility 75+ gives +1 food on food tiles, below 20 −1. Worked irrigated
  tiles wear out (half as fast with Crop Rotation; Chemistry fertilizers restore
  them), unworked land drifts back to its soil's level, mines and industrial zones
  spoil land, volcanic ash enriches it.
- **Drift.** Each terrain has a climate envelope and a list of terrains it may turn
  into (`drifts`). When the climate a tile feels leaves its envelope, pressure builds
  and the tile changes one step (desert → steppe → plains → grassland → forest,
  tundra ↔ taiga ...). Forests and jungles never grow over farmed tiles. New water
  (canal, dam, irrigation) makes the tiles around change four times faster for 20
  turns: a desert next to a new canal turns to steppe in about 7 turns. A fresh map
  is calibrated to be at rest.
- **Local heat.** Cities (+0.1 °C per citizen, doubled after Industrialization,
  over 1–2 rings), industrial zones and factories, mines, farms and felled forests
  warm the land around them; Renewable Energy halves industrial heat. Industry and
  farms add to global emissions that forests absorb; emissions slowly warm the
  whole planet.
- **Forests** cool and moisten their tile and their neighbors (jungle −1.5 °C,
  forest −1, taiga −0.5); a massif of 6+ connected forest tiles acts 1.5 times
  stronger and brings rain to its neighbors. In drought or heat forests may burn
  (fire spreads) and grow back after about 25 turns.
- **Terraforming** by workers: clear forest `X` (Bronze Working: open land and 20
  shields for the nearest city, warmer and drier), plant forest `L` (Forestry:
  saplings grow in 12 turns into forest, taiga or jungle by the climate), drain swamp
  `O` (Construction), canal `K` (Construction, from a neighboring river), divert
  river `V` (Industrialization: the old bed dries in about 15 turns), dam `J`
  (Electricity: floods the tile upstream into a reservoir, +2 production).
- **Volcanoes** have a character set in the map (eruption chance per turn and power
  1..3; the generator rolls it, the editor edits it), on land and under the sea.
  Most eruptions are weak (ash, more fertile land). Strong ones smoke for 2 turns
  first (with Seismology the tile panel and a message give the forecast), then lava
  runs 1–4 tiles downhill (burns improvements and units, takes citizens from a city
  in its way), cools into a lava field after 5 turns that weathers into very fertile
  volcanic land after 40; lava reaching the sea makes new land. An ash cloud drifts
  downwind for a few turns (no flights there in later eras). Underwater eruptions
  sink nearby ships, make deep water shallower and raise volcanic islands from
  shallow seas.

Selecting a unit highlights where it can go this turn (green) and next turn
(blue), the enemies it can attack (red) and, for settlers, where a city can be
founded; hovering a tile shows the route, the turns to get there and, for an
attack, the chance to win.

### Map display modes

The switches above the minimap (and keys `1`–`6`) recolor the map and the minimap:

- **Terrain**: the plain map.
- **Resources**: dims the land and lights up discovered deposits with the turns of
  extraction left; surveyed tiles are shaded.
- **Trade**: gold by tile trade inside borders (roads and rivers show up), trade of
  every worked tile and the total trade of each of your cities.
- **Religion**: city territory in the color of the civilization that founded its
  religion; holy cities are outlined.
- **State support**: city territory green, yellow or red by the city's support,
  with the number over each city.
- **Climate**: temperature from blue (cold) to red (hot) with climate zone boundaries.

The mode stays for the whole session. Shared code: `libs/gdcore/ui/map_overlay.gd`.

### State support

Every city has state support from 0 to 100 (`libs/gdcore/core/support.gd`,
`support:` in `assets/config/rules.yaml`). Each round it moves a few points toward
a target made of:

- the share of the country's own culture and religion among all influence reaching
  the city (cities within `radius`, weaker with distance; foreign religion counts
  for the civilization that founded it, and influence from a country at war is
  multiplied by `war_multiplier`);
- the city's happiness and disorder, and disorder in the country's cities nearby;
- whether the city follows the state religion, distance to the capital, the garrison;
- `support` effects of buildings, civics and governments (monument, temple,
  cathedral, amphitheater, palace, monarchy, early empire, nationalism).

Unhappy cities radiate less culture and religion, so unrest spreads to borderlands.
Below 60 the city loses 10% of shields, science and gold, below 30 it loses 25% and
stops growing, and after 5 turns below 10 it defects to the strongest foreign
influence (the capital never drops below 30; a freshly captured city with a
garrison is held). Loyal cities (80+) give +1 culture. The city screen shows the
support bar with its target (hover for the breakdown) and a strip of whose
influence reaches the city; cities in unrest blink on the map. The AI garrisons
shaky cities, builds temples and raises luxury.

### Tile loyalty and revolts

Populated tiles have their own loyalty, 0..100 (`libs/gdcore/core/tile_loyalty.gd`,
`tile_loyalty:` in `rules.yaml`). A worked tile holds 1 person (2 with a farm or
mine), a district 2 plus its specialists; tiles with fewer than 2 people never
change hands or revolt. Each round a tile moves up to 10 points toward a target
made of its share of own vs foreign culture and religion reaching it, a quarter of
its city's support, and the loyalty of its populated neighbors.

- **Going over.** Only in war: a populated border tile (not a district or city
  center) below 40 loyalty, loyal to an enemy whose land it touches, goes over to
  that enemy's nearest city with 0.2% a round per point below 40 (at most 6%,
  a third with an own military unit on or next to it).
- **Revolts** (`libs/gdcore/core/revolts.gd`, `revolts:` in `rules.yaml`). A
  populated tile below 15 loyalty in a city below 30 support rises with 3% a round
  in peace and 6% while its owner is at war. In a war with the country the tile is
  loyal to, half the time that country's militia appears; otherwise bandits.
- **Bandits** are a hidden player at war with everyone that never takes a turn
  and does not count as a civilization. They pillage improvements, sack an
  undefended city next to them (a citizen and 25% of the owner's gold), and
  scatter after 15 turns. Beating one pays 25 gold; the AI hunts them.

The State support map mode colors populated tiles by their loyalty and hatches
tiles that may go over this round in the enemy's color; the tile panel shows the
people, loyalty, whom the tile leans to and the chance.

### Roads, rivers and bridges

| Road | Tech | Move along | Build | Tile bonus |
|------|------|-----------|-------|-----------|
| Dirt road (`road`) | — | 1/3 | 2 turns | +1 trade on grassland, plains, desert |
| Stone road | Construction | 1/4 | 3 | also +1 trade on hills |
| Asphalt road | Combustion | 1/6 | 3 | +2 trade on grassland, plains, desert |
| Railroad | Railroad | 1/12 | 4 | +1 shields on most land |

Each road upgrades the previous one in place (`upgrades_from`, `move_cost` in
twelfths of a move point; `Unit.MP` = 12). A step between two roads costs the
slower one; a city takes the speed of the road leading into it.

### Terrain

| Terrain | Food / shields / trade | Move | Notes |
|---------|-----------------------|------|-------|
| Deep ocean | 1 / 0 / 1 | 1 | far from land; `coastal` ships (trireme) cannot enter |
| Ocean | 1 / 0 / 2 | 1 | |
| Shallow sea | 2 / 0 / 2 | 1 | next to land |
| Lake | 2 / 0 / 2 | 1 | fresh water |
| Grassland, plains, steppe, desert | 2/0/0, 1/1/0, 1/1/1, 0/1/0 | 1 | `blend: true`: soft ragged edges between them, no dark rim |
| Oasis | 3 / 1 / 1 | 1 | fresh water in the desert |
| Palm grove | 2 / 1 / 0 | 1 | warm coasts |
| Forest, taiga, jungle, swamp | 1/2/0, 1/2/0, 1/0/0, 1/0/0 | 2 | taiga is the cold forest |
| Hills, canyon | 1/0/0, 0/1/1 | 2 | canyon +75% defense |
| Mountains, volcano | 0/1/0, 0/2/0 | 3 | a volcano gives +1 food to every land tile around it (`neighbor_bonus`) |
| Snowy peaks | 0 / 1 / 0 | — | `impassable: true` for land units |

### How the map is drawn

The map looks like one continuous painting rather than a grid of tiles
(`libs/gdcore/ui/map_renderer.gd`):

- **Seamless ground.** Every terrain has a tiling `ground.png`; each hex is a
  polygon textured by its world position, so patterns run on across cells.
- **Soft edges.** A terrain with a higher `blend_priority` spreads a ragged strip
  of its ground into lower neighbors (land and water separately: deep ocean,
  ocean and shallows fade into each other too).
- **Coast.** Hex corners where land meets water are rounded off (convex land
  corners cut, concave ones filled), with a sand line and surf.
- **Features.** `features` in a terrain's `info.yaml` put things on the ground
  (`feature_<i>.png`): `trees` on a jittered world grid that thins out at the
  forest edge, `peaks` clustered and joined to neighbors into ranges, or a
  centered `decal` (volcano, oasis, canyon).
- **Fog of war as an old map.** A fourth chunk layer holds a fog mask drawn
  through `libs/gdcore/ui/fog.gdshader`: unexplored land is plain old paper
  (`assets/ui/fog_paper.png`, generated by `tools/gen_sprites.py`), areas seen
  before show the terrain beneath redrawn in sepia ink on that paper; both have
  ragged soft edges. The minimap uses the same colors.
- **Speed.** The map is baked into 16x16-cell chunk textures in three layers
  (ground, features and roads, per-turn state: fog, borders, tints, resources,
  districts). A chunk is re-baked only when its cells change (`HexMap.touch`) or,
  for the state layer, when something happens in the world. Cities, units,
  paths and highlights are drawn live on top. The smoke tour prints the frame rate while
  panning zoomed out (about 120 frames a second on its 60x40 map).
- `Ctrl+G` shows the hex grid.

Map generators (`maps/generators/*.yaml`) also make lakes in low inland basins
(`lakes_per_1000`; rivers stuck in a basin end in a lake), mountain streams that
join rivers (`streams_per_river_cell`), deltas where big rivers meet an open coast
(`delta_min_river`, `delta_chance`; a delta cell gets +1 food from
`features/delta`) and oases in dry deserts (`oasis_chance`). Lakes and oases are
terrain with `fresh_water: true`: farms on or next to them need no other water.
River width follows the river cells upstream (`HexMap.river_size`): thin light
streams near the source (stepped over freely, `movement.stream_max_size`), up to
4 px for big rivers; mouths without a delta widen into an estuary.
`godot --headless --path apps/desktop -s res://addons/gdcore/tests/genstats.gd -- continents 1`
prints how many of each a generated map has; the map editor takes
`-- --smoke=<png> --smoke-gen=continents:1 --smoke-focus=delta|lake|oasis|stream`.

Rivers run through cell centers and meander differently in every cell (a seeded bend near the center; ends always cross the middle of an edge, so cells join seamlessly). Stepping onto a river cell across the river (not
along its flow) costs one more move and gets no road bonus; heavy units
(catapult, cannon, artillery, chariot) stop there. Bridges are built by workers
on river cells that have a road:

| Bridge | Tech | Build | Carries at full speed |
|--------|------|-------|----------------------|
| Wooden | Construction | 3 turns | dirt road |
| Stone | Bridge Building | 4 | stone road |
| Steel | Railroad | 5 | asphalt and rails |

A faster road crosses a slower bridge at the bridge's speed.

### Resources and deposits

Every resource on the map is a deposit with a depth and an amount, rolled at the
start of a game inside the bounds in the resource's `info.yaml`:

```yaml
deposit:
  renewable: false
  depth: {min: 0, max: 2}          # 0 seen by any unit, 1 found by workers, 2 by geologists
  depth_weights: [40, 35, 25]      # chance of each depth, percent
  amount: {min: 30, max: 300}      # turns of extraction at normal abundance
  extract_tech: {"1": bronze_working, "2": mining}
```

The terrain changes deposits on it (`deposits: {depth_shift, amount_pct,
extract_tech}` in the terrain's `info.yaml`; mountains hide deposits deeper and
need Mining). Players discover deposits themselves: surface ones on sight, the
rest with the Survey order (`P`) of workers and geologists. A worked
non-renewable deposit loses one turn of amount per turn and disappears when it
runs out. New games choose resource amounts (scarce/normal/rich) and how deep
deposits hide; scenario maps can fix `depth` and `amount` per deposit.

## Screen sizes

The interface is laid out for a 1280x720 base window and scaled to the window and
screen density (autoload `UiScale`): `min(width / 1280, height / 720)`, in steps of
25%, from 100% to 250% (Retina gets 200% and more). Players can pick Auto or
75-200% in the main menu and the game menu; Cmd+F toggles fullscreen. The map
zooms separately in whole pixel steps, so the pixel art stays sharp. Dialogs size
themselves to the screen and scroll; the city screen stacks into one column and
the toolbar shows only icons on narrow windows. The smallest window is 1024x600.

Check every layout at once (game and editor, 1024x600 up to 2880x1800):

```bash
tools/screenshots.sh
```

## Game objects

Every game object lives in its own folder; the folder name is its id:

```
assets/objects/units/legion/
  info.yaml          the object's data (validated by assets/schemas/units.schema.json)
  description.md     text for players, "## en" and "## ru" sections
  sprite.png         main picture; more pictures sit next to it (sprite_1.png, walls.png ...)
  sprite.yaml        written by tools/gen_sprites.py: which PNGs it generated
  sounds/attack.yaml optional object sounds (FM), e.g. a unit's attack
```

```yaml
# assets/objects/units/legion/info.yaml
order: 80                      # sort key inside the type (tech tree, build lists)
name: {en: Legion, ru: Легион}
glyph: Le
domain: land
cost: 40
attack: 4
defense: 2
moves: 1
requires_tech: iron_working
obsoleted_by: musketeers
```

To add an object, create its folder with an `info.yaml`; nothing else needs to
change. Each type folder has a README.md with its fields. Global settings that are
not objects stay in `assets/config/` (rules, UI strings), `assets/sounds/`
(instruments, shared sounds) and `maps/`.

Sprites: `tools/gen_sprites.py` draws the original pixel art into the object
folders, and `tools/gen_ui.py` draws the interface (9-slice frames, buttons,
ribbons, yield icons, citizen figures), leader portraits and an `icon.png` for
every building, wonder, tech, civic, government, belief and specialist. A PNG that is not listed in the folder's `sprite.yaml` is treated as
hand-drawn and is never overwritten (`--force` overrides). Objects without a sprite
fall back to procedural art.

App icon: `tools/gen_icon.py` draws it (32x32 pixel art plus a 16x16 variant) and
writes `apps/desktop/icons/`: `icon.png` (project and window icon), `icon.ico`
(Windows exe), `icon.icns` (macOS app) and `linux/<size>/dictators.png` with a
`dictators.desktop` entry, which `tools/build_release.sh linux` puts next to the binary.

## Data and hot reload

There are no balance numbers in code.
`tools/build_data` walks `assets/objects/`, validates every `info.yaml` against its
schema, rejects stray files and folders, checks cross references
(unit -> tech, building -> district, adjacency -> terrain, map -> terrain and civs ...)
and cycles in the trees, and writes JSON into `assets/build/` (sprite paths, sounds
and descriptions included). Errors look like `file:line: path: message`, and
nothing is written when there is an error.

While editing data keep this running:

```bash
tools/build_data --watch
```

The game reloads data a second after each rebuild, or at once with `F5`.

### Effects

Techs, civics, governments, beliefs, districts and buildings describe what they do
with the same list of effects, for example:

```yaml
effects:
  - { kind: yield_pct, yield: science, value: 50 }
  - { kind: tile_yield, terrain: [ocean], yield: food, value: 1 }
  - { kind: production_pct, target: district, value: 25 }
```

Kinds: `yield_flat`, `yield_pct`, `tile_yield`, `tile_penalty`, `unit_strength_pct`,
`housing`, `content`, `free_upkeep`, `corruption_pct`, `corruption_reduction`,
`production_pct`, `specialist_yield`, `war_unhappiness`, `religion_pressure`,
`city_defense_pct`, `veteran_units`, `unit_moves`, `yield_per_follower`, `support`.
A new effect of an existing kind needs no code. See `libs/gdcore/core/modifiers.gd`.

### Sounds

Sounds imitate the AdLib / Sound Blaster FM music of early-90s DOS strategy games.
`assets/sounds/instruments.yaml` defines two-operator FM instruments; every other
file there is one shared sound made of voices playing notes (`{ note: C5, ms: 120 }`).
An object can have its own sounds in `sounds/` inside its folder (a unit's
`sounds/attack.yaml` replaces the shared battle sound). No audio files are needed.

### Sprites

The pixel art is original and generated from code: `tools/gen_sprites.py` draws it
into the object folders with a small fixed palette, 1px black outlines and
dithering (no dependencies, deterministic output). Re-run it after changing the
script, and commit the PNGs:

```bash
python3 tools/gen_sprites.py --preview /tmp/sprites.png
```

| File in the object folder | Size | Notes |
|------|------|-------|
| `terrain/<id>/sprite.png`, `sprite_<n>.png` | 28x32 | hex tile, transparent outside the hex; `_1`.. are variants |
| `units/<id>/sprite.png` | 16x16 | drawn on the owner-colored box |
| `districts/city_center/city_<1-3>.png`, `walls.png` | 20x20, 24x24 | city tier by size (1-3, 4-7, 8+); walls when the city has a defense bonus |
| `districts/<id>/sprite.png` | 28x32 | hex overlay on the map and in the city view |
| `resources/<id>/sprite.png` | 10x10 | icon |
| `improvements/<id>/sprite.png` | 28x32 | land improvements (farm, mine); the icon of roads and bridges |
| `improvements/<road>/mask_NN.png` | 28x32 | one per set of connected neighbors (bit d = direction E, SE, SW, W, NW, NE); edges meet mid-side so roads join seamlessly |
| `improvements/<bridge>/deck_<d>.png` | 28x32 | bridge deck toward direction d, drawn over the river under the road |

A PNG not listed in the folder's `sprite.yaml` is hand-drawn and is kept on
regeneration (`--force` overrides). A missing file falls back to the procedural
placeholder, so new content works before it has art.

## Map editor

`apps/mapeditor` paints terrain, resources, improvements, rivers, start positions and
climate (warmer, colder, wetter, drier; or recompute it from the terrain), soil and
fertility, volcanoes and underwater volcanoes with their character,
fills areas, undoes and redoes, runs the generator, saves YAML into `maps/scenarios/`
(validated through `tools/build_data`) and launches the game on the current map.

## Tests

```bash
tools/run_tests.sh
```

Builds the data and runs `libs/gdcore/tests/test_*.gd` headless, including a full
all-AI game. A run fails on a failed check or any script error. `sim.gd` prints the
statistics of a long all-AI game and, at the end, the turn and year each era was
first entered (a full 500-turn game takes about 3.5 minutes):

```bash
godot --headless --path apps/desktop -s res://addons/gdcore/tests/sim.gd -- 250 5
```

Network checks: `make test-net` runs a host and two players in one process over
WebRTC (local signaling server) and over ENet; `-- --smoke-net=<dir>` tours the
multiplayer screens with screenshots. `make test-mcp` plays a turn of the AI
friend's MCP seat against a host (see [docs/mcp.md](docs/mcp.md)).

## Release build

```bash
tools/build_release.sh [--skip-tests] [macos|windows|linux|all ...]
```

Builds data, runs tests and exports from this Mac (default platform: macos):

| Platform | Make target | Output in `build/` |
|---|---|---|
| macOS (universal, ad-hoc signed) | `make build-macos` | `Dictators.app`, `Dictators-<version>.dmg` |
| Windows x86_64 | `make build-windows` | `windows/Dictators.exe`, `Dictators-<version>-windows-x86_64.zip` |
| Linux x86_64 | `make build-linux` | `linux/Dictators.x86_64`, `Dictators-<version>-linux-x86_64.tar.gz` |

`make build-all` runs the tests once and builds all three. Needs the Godot export
templates for each platform; the presets are in `apps/desktop/export_presets.cfg`.
The WebRTC library for each platform is shipped next to the executable.
For distribution outside your own Macs, set a Developer ID and notarization in
`apps/desktop/export_presets.cfg`.

## Development rules

- Game logic lives in `libs/gdcore/core` and never depends on scenes.
- Scenes in `apps/*` only show state and send commands to `World`.
- No balance numbers in code: everything is in `assets/objects/` and `assets/config/`.
- GDScript static typing is mandatory (untyped declarations are errors).
- Code, comments and docs are in English; player-facing text is in `strings.yaml`.
