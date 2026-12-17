class_name World
extends RefCounted
## The whole game state and every rule-changing command. Scenes never change the
## state directly: they call commands here and redraw on `event` / `changed`.
## No dependency on nodes or scenes, so it runs headless in tests.

signal event(kind: String, info: Dictionary)
signal changed

const NO_OWNER: int = -1

var data: GameData
var map: HexMap
var players: Array[Player] = []
var units: Dictionary = {}        # id -> Unit
var cities: Dictionary = {}       # id -> City
var turn: int = 1
var current: int = 0              # index of the player whose turn it is
var next_id: int = 1
var rng: RandomNumberGenerator = RandomNumberGenerator.new()
var game_seed: int = 0
var tile_owner: PackedInt32Array = PackedInt32Array()
var tile_city: PackedInt32Array = PackedInt32Array()
var tile_loyalty: Dictionary = {}  # populated cell -> loyalty 0..100 (see TileLoyalty)
var tile_pull: Dictionary = {}     # populated cell -> player it leans to (-1 none)
var bandit_since: Dictionary = {}  # bandit unit id -> turn it rose (see Revolts)
# Living map (see LivingMap, Volcanoes); saved.
var pressure: Dictionary = {}      # cell -> terrain transition pressure
var water_until: Dictionary = {}   # cell -> turn until which new water speeds changes up
var timers: Dictionary = {}        # cell -> [turn, kind, data]: lava cooling, saplings, regrowth, drying beds
var cleared: Dictionary = {}       # cell -> true: felled forest (warmer)
var ash: Dictionary = {}           # cell -> turns of ash cloud left (no flights)
var rumble: Dictionary = {}        # volcano cell -> turns until its strong eruption
var emissions: float = 0.0         # accumulated global emissions
var living_version: int = 0        # LivingMap.LIVING_VERSION the map was calibrated with
# Derived each round (not saved).
var warming: float = 0.0           # global deg C from emissions
var local_temp: PackedFloat32Array = PackedFloat32Array()  # deg C added by people and forests
var local_hum: PackedFloat32Array = PackedFloat32Array()
var own_temp: PackedFloat32Array = PackedFloat32Array()    # the tile's own microclimate part
var own_hum: PackedFloat32Array = PackedFloat32Array()
var heat_sources: Array = []       # [cell, deg C, radius, kind]
var wonders: Dictionary = {}      # building id -> city id
var treaties: Array[Dictionary] = []     # { kind: open_borders|alliance|resource, a, b, until, id? } (see Diplomacy)
var memory: Dictionary = {}                # "a:b" -> [ { reason, value, until } ]: what a remembers about b
var deal_offers: Array[Dictionary] = []    # deals waiting for a human: { from, to, give, get }
var deal_mutes: Dictionary = {}             # "from:to" -> turn until which `to` refuses offers from `from` (Diplomacy.mute_offers)
var _dip_cache: Dictionary = {}
var trade_routes: Array[Dictionary] = []  # { from, to, owner, sea, since } (see Trade)
var supply_deals: Array[Dictionary] = []   # oil and gas supply contracts (see Pipelines)
var supply_offers: Array[Dictionary] = []  # contract offers waiting for a human (see Pipelines)
var pipe_next_id: int = 0
var pipe_version: int = 0                  # bumped when pipes or contracts change (cache key)
var _pipe_cache: Dictionary = {}
var plant_owner: Dictionary = {}           # power plant cell -> player who built it (see PowerGrid)
var _grid_cache: Dictionary = {}
var watch: Dictionary = {}               # watch posts: owner, lit fires, warned cities (see WatchPosts)
var wonder_finders: Dictionary = {}
var great_people_born: Dictionary = {}
var projects_done: Dictionary = {}   # project building id -> player who finished it first
var fallout: Dictionary = {}         # cell -> turns of radioactive fallout left
var congress: Dictionary = {}        # see Congress
var sea_level: int = 0               # sea rises so far (see ClimateChange)
var history: Array[Dictionary] = []  # notable events: { turn, player, key, args }
var score_history: Dictionary = {}   # player id (string) -> [score every 10 turns]  # great person id -> player  # natural wonder id -> player who saw it first
var religions: Dictionary = {}    # religion id -> { name, founder, beliefs, holy_city }
var peace_offers: Dictionary = {} # from player id -> to player id (offers waiting for a human)
var game_over: bool = false
var winner: int = -1
var victory: String = ""
var messages: Array[Dictionary] = []  # { turn, player, key, args }
## Game settings chosen at the start: { abundance: scarce|normal|rich, concealment: shallow|normal|deep,
## speed: rules.speeds id, difficulty: rules.difficulty id }.
var settings: Dictionary = {"abundance": "normal", "concealment": "normal", "speed": "standard", "difficulty": "prince"}
## Object with play_turn(world, player); set by the app (see AIPlayer).
var ai: Object = null
## Network games: receives every command the UI issues through `cmd` (see WorldCommands).
var command_sink: Callable = Callable()
## Network games: true while another player moves (commands from the UI do nothing).
var command_lock: bool = false
## The UI changes the world through commands: world.cmd.move_unit(uid, cell).
var cmd: WorldCommands:
	get:
		return WorldCommands.new(self)

var _unit_cells: Dictionary = {}  # Vector2i -> Array[int]
var _city_cells: Dictionary = {}  # Vector2i -> city id
var _district_cells: Dictionary = {}  # Vector2i -> city id
var _land: Dictionary = {}        # terrain id -> bool


# ---------------------------------------------------------------- setup

## Creates a new game on a map. civs: civilization ids, one per player;
## humans: matching flags. Start positions come from the map or are chosen here.
func setup(data_: GameData, map_: HexMap, civs: Array[String], humans: Array[bool], seed_: int) -> void:
	data = data_
	map = map_
	game_seed = seed_
	rng.seed = seed_
	_init_terrain()
	tile_owner.resize(map.size())
	tile_owner.fill(NO_OWNER)
	tile_city.resize(map.size())
	tile_city.fill(-1)
	players.clear()
	for i: int in civs.size():
		var p := Player.new()
		var civ: Dictionary = data.get_item("civilizations", civs[i])
		p.id = i
		p.civ = civs[i]
		p.color = Color.html(str(civ.get("color", "#ffffff")))
		p.human = humans[i]
		p.government = str(data.rule("government.start", "despotism"))
		p.science_rate = data.rule_int("economy.default_science_rate", 50)
		p.luxury_rate = data.rule_int("economy.default_luxury_rate", 0)
		p.visibility.resize(map.size())
		p.visibility.fill(Player.VIS_UNKNOWN)
		for t: String in civ.get("start_techs", []):
			p.techs[t] = true
		p.era = era_of_player(p)
		players.append(p)
	var starts: Array[Vector2i] = _start_positions()
	for i: int in players.size():
		var civ2: Dictionary = data.get_item("civilizations", players[i].civ)
		var has_scenario_units := false
		for su: Dictionary in map.units:
			if su.get("civ", "") == players[i].civ:
				has_scenario_units = true
				create_unit(str(su["id"]), i, Vector2i(int(su["x"]), int(su["y"])))
		if not has_scenario_units and i < starts.size():
			for uid: String in civ2.get("start_units", []):
				create_unit(unit_for_civ(uid, players[i].civ), i, starts[i])
	for sc: Dictionary in map.cities:
		var pid: int = player_index_of_civ(str(sc.get("civ", "")))
		if pid >= 0:
			var city: City = _create_city(pid, Vector2i(int(sc["x"]), int(sc["y"])), str(sc.get("name", "")))
			city.size = maxi(1, int(sc.get("size", 1)))
			Economy.auto_assign(self, city)
	Deposits.roll_all(self)
	LivingMap.ensure(self)
	turn = 1
	current = 0
	for p2: Player in players:
		update_visibility(p2.id)


func _init_terrain() -> void:
	_land.clear()
	for t: Dictionary in data.all("terrain"):
		_land[t["id"]] = t.get("domain", "land") == "land"
	map.land_lookup = _land
	Climate.ensure(map, data)


func player_index_of_civ(civ: String) -> int:
	for p: Player in players:
		if p.civ == civ:
			return p.id
	return -1


## Start cells: the map's start list (matching civs first), then generated ones.
func _start_positions() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var used: Dictionary = {}
	for p: Player in players:
		var pos := Vector2i(-1, -1)
		for s: Dictionary in map.starts:
			if s.get("civ", "") == p.civ:
				pos = Vector2i(int(s["x"]), int(s["y"]))
		out.append(pos)
	for s2: Dictionary in map.starts:
		used[Vector2i(int(s2["x"]), int(s2["y"]))] = out.has(Vector2i(int(s2["x"]), int(s2["y"])))
	for i: int in out.size():
		if out[i].x >= 0:
			continue
		for s3: Dictionary in map.starts:
			var c := Vector2i(int(s3["x"]), int(s3["y"]))
			if not bool(used.get(c, false)) and not s3.has("civ"):
				out[i] = c
				used[c] = true
				break
	var taken: Array[Vector2i] = []
	for c2: Vector2i in out:
		if c2.x >= 0:
			taken.append(c2)
	for i2: int in out.size():
		if out[i2].x < 0:
			out[i2] = find_start_position(taken)
			taken.append(out[i2])
	return out


## A good land tile far from the given cells, chosen from a random sample.
func find_start_position(taken: Array[Vector2i]) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_score := -1.0
	for attempt: int in 600:
		var c := Vector2i(rng.randi_range(0, map.width - 1), rng.randi_range(2, maxi(2, map.height - 3)))
		if not is_land(c) or map.terrain_at(c) in ["mountains", "arctic", "snow_mountains", "volcano", "canyon"]:
			continue
		var min_d := 999
		for t: Vector2i in taken:
			min_d = mini(min_d, map.distance(c, t))
		var land := 0
		var food := 0
		for n: Vector2i in map.cells_in_radius(c, 2):
			if is_land(n):
				land += 1
			food += int(data.find("terrain", map.terrain_at(n)).get("yields", {}).get("food", 0))
		if land < 8:
			continue
		var score: float = float(mini(min_d, 20)) * 3.0 + float(food) + float(land) * 0.5
		if score > best_score:
			best_score = score
			best = c
	if best.x < 0:
		for i: int in map.size():
			if map.is_land_index(i):
				return map.cell_of(i)
	return best


# ---------------------------------------------------------------- queries

func player(id: int) -> Player:
	return players[id] if id >= 0 and id < players.size() else null


func current_player() -> Player:
	return players[current]


func civ_name(pid: int, lang: String = "en") -> String:
	return GameData.text_of(data.find("civilizations", players[pid].civ), "name", lang)


func is_land(cell: Vector2i) -> bool:
	return bool(_land.get(map.terrain_at(cell), false))


func unit_def(unit: Unit) -> Dictionary:
	return data.find("units", unit.type)


func has_ability(unit: Unit, ability: String) -> bool:
	return (unit_def(unit).get("abilities", []) as Array).has(ability)


func is_military(unit: Unit) -> bool:
	return GameData.int_of(unit_def(unit), "attack") > 0


func domain_of(unit: Unit) -> String:
	return str(unit_def(unit).get("domain", "land"))


## Full move points of a unit, in twelfths (Unit.MP).
func full_moves(unit: Unit) -> int:
	var moves: int = GameData.int_of(unit_def(unit), "moves", 1)
	for e: Dictionary in Modifiers.of_kind(Modifiers.player_effects(self, player(unit.owner)), "unit_moves"):
		if not e.has("domain") or e["domain"] == domain_of(unit):
			moves += int(e["value"])
	return moves * Unit.MP


func units_at(cell: Vector2i) -> Array[Unit]:
	var out: Array[Unit] = []
	for uid: int in _unit_cells.get(map.wrap_cell(cell), []):
		out.append(units[uid])
	return out


func units_of(pid: int) -> Array[Unit]:
	var out: Array[Unit] = []
	for uid: int in units:
		var u: Unit = units[uid]
		if u.owner == pid:
			out.append(u)
	return out


func cities_of(pid: int) -> Array[City]:
	var out: Array[City] = []
	for cid: int in cities:
		var c: City = cities[cid]
		if c.owner == pid:
			out.append(c)
	return out


func city_at(cell: Vector2i) -> City:
	var cid: int = _city_cells.get(map.wrap_cell(cell), -1)
	return cities.get(cid, null)


func unit(uid: int) -> Unit:
	return units.get(uid, null)


func city(cid: int) -> City:
	return cities.get(cid, null)


## District id on a tile; "city_center" for city tiles, "" otherwise.
func district_id_at(cell: Vector2i) -> String:
	var c: Vector2i = map.wrap_cell(cell)
	if _city_cells.has(c):
		return "city_center"
	var cid: int = _district_cells.get(c, -1)
	if cid < 0:
		return ""
	return str((cities[cid] as City).districts.get(c, ""))


func district_city(cell: Vector2i) -> City:
	return cities.get(_district_cells.get(map.wrap_cell(cell), -1), null)


func owner_at(cell: Vector2i) -> int:
	return tile_owner[map.index_of(cell)] if map.in_bounds(cell) else NO_OWNER


func tile_city_id(cell: Vector2i) -> int:
	return tile_city[map.index_of(cell)] if map.in_bounds(cell) else -1


func palace_id() -> String:
	for b: Dictionary in data.all("buildings"):
		if bool(b.get("capital", false)):
			return b["id"]
	return "palace"


func capital_of(pid: int) -> City:
	var pal: String = palace_id()
	for c: City in cities_of(pid):
		if c.has_building(pal):
			return c
	return null


func has_enemy_unit(cell: Vector2i, pid: int) -> bool:
	for u: Unit in units_at(cell):
		if u.owner != pid and player(pid).is_at_war(u.owner):
			return true
	return false


func units_supported_by(c: City) -> Array[Unit]:
	var out: Array[Unit] = []
	for uid: int in units:
		var u: Unit = units[uid]
		if u.home_city == c.id:
			out.append(u)
	return out


## True when the player is at war with another civilization (bandits, who are
## at war with everyone, do not count).
func in_war(pid: int) -> bool:
	for other: int in player(pid).at_war:
		if not player(other).barbarian:
			return true
	return false


## Military units of a city that stand outside their owner's territory.
func military_units_abroad(c: City) -> int:
	var n := 0
	for u: Unit in units_supported_by(c):
		if is_military(u) and owner_at(u.cell) != c.owner:
			n += 1
	return n


func tiles_worked_by_others(c: City) -> Dictionary:
	var out: Dictionary = {}
	for cid: int in cities:
		if cid == c.id:
			continue
		for w: Vector2i in (cities[cid] as City).worked:
			out[w] = true
	return out


func religion_followers(rel_id: String) -> int:
	var n := 0
	for cid: int in cities:
		if (cities[cid] as City).religion == rel_id:
			n += 1
	return n


## Year of the current turn. Slower game speeds stretch the calendar.
func year() -> int:
	return year_of_turn(turn)


func year_of_turn(t_: int) -> int:
	var eff: int = 1 + (t_ - 1) * 100 / speed_pct()
	var y: int = data.rule_int("calendar.start_year", -4000)
	var t := 1
	for step: Dictionary in data.rule("calendar.steps", []):
		var until: int = int(step["until_turn"])
		var years: int = int(step["years"])
		while t < eff and t < until:
			y += years
			t += 1
	if y == 0:
		y = 1
	return y


## Game speed in percent of standard (rules.speeds).
func speed_pct() -> int:
	return maxi(10, int(_setting_entry("speeds", "speed").get("pct", 100)))


## Last turn of the game at this speed.
func max_turns() -> int:
	return data.rule_int("calendar.max_turns", 500) * speed_pct() / 100


## The rules.speeds / rules.difficulty entry chosen in settings (or the default).
func _setting_entry(section: String, key: String) -> Dictionary:
	var sec: Dictionary = data.rule(section, {})
	var want: String = str(settings.get(key, sec.get("default", "")))
	for e: Dictionary in sec.get("list", []):
		if str(e.get("id", "")) == want:
			return e
	for e2: Dictionary in sec.get("list", []):
		if str(e2.get("id", "")) == str(sec.get("default", "")):
			return e2
	return {}


func difficulty() -> Dictionary:
	return _setting_entry("difficulty", "difficulty")


# ---------------------------------------------------------------- eras

## Era ids in historical order.
func era_ids() -> Array[String]:
	var out: Array[String] = []
	for e: Dictionary in data.all("eras"):
		out.append(str(e["id"]))
	return out


func era_index(era_id: String) -> int:
	return maxi(0, era_ids().find(era_id))


## The latest era among the player's techs (the first era with none).
func era_of_player(p: Player) -> String:
	var ids: Array[String] = era_ids()
	if ids.is_empty():
		return ""
	var best := 0
	for t: String in p.techs:
		best = maxi(best, ids.find(str(data.find("techs", t).get("era", ids[0]))))
	return ids[best]


## Moves the player into a new era after a tech; never back. Emits "era".
func update_era(p: Player) -> void:
	var now: String = era_of_player(p)
	if p.era.is_empty():
		p.era = now
		return
	if era_index(now) > era_index(p.era):
		p.era = now
		message(p.id, "msg_era", [civ_key(p.id), "eras:" + now])
		record(p.id, "hist_era", [civ_key(p.id), "eras:" + now])
		event.emit("era", {"player": p.id, "era": now})


func alive_players() -> Array[Player]:
	var out: Array[Player] = []
	for p: Player in players:
		if p.alive:
			out.append(p)
	return out


## Notes an event for the history screen.
func record(pid: int, key: String, args: Array = []) -> void:
	history.append({"turn": turn, "year": year(), "player": pid, "key": key, "args": args})


func message(pid: int, key: String, args: Array = []) -> void:
	messages.append({"turn": turn, "player": pid, "key": key, "args": args})
	if messages.size() > 400:
		messages.remove_at(0)


# ---------------------------------------------------------------- units

func create_unit(type_id: String, pid: int, cell: Vector2i, home: int = -1) -> Unit:
	var u := Unit.new()
	u.id = next_id
	next_id += 1
	u.type = type_id
	u.owner = pid
	u.cell = map.wrap_cell(cell)
	u.home_city = home
	units[u.id] = u
	u.moves_left = full_moves(u)
	_index_unit(u)
	return u


func _index_unit(u: Unit) -> void:
	var list: Array = _unit_cells.get(u.cell, [])
	list.append(u.id)
	_unit_cells[u.cell] = list


func _unindex_unit(u: Unit) -> void:
	var list: Array = _unit_cells.get(u.cell, [])
	list.erase(u.id)
	if list.is_empty():
		_unit_cells.erase(u.cell)
	else:
		_unit_cells[u.cell] = list


func _place_unit(u: Unit, cell: Vector2i) -> void:
	var cargo_list: Array[Unit] = cargo_of(u)
	_unindex_unit(u)
	u.cell = map.wrap_cell(cell)
	_index_unit(u)
	for cargo: Unit in cargo_list:
		_unindex_unit(cargo)
		cargo.cell = u.cell
		_index_unit(cargo)


func remove_unit(uid: int) -> void:
	var u: Unit = units.get(uid, null)
	if u == null:
		return
	for cargo: Unit in cargo_of(u):
		if not is_land(u.cell):
			remove_unit(cargo.id)
		else:
			cargo.transport = -1
	_unindex_unit(u)
	units.erase(uid)


func cargo_of(ship: Unit) -> Array[Unit]:
	var out: Array[Unit] = []
	for uid: int in _unit_cells.get(ship.cell, []):
		var u: Unit = units[uid]
		if u.transport == ship.id:
			out.append(u)
	return out


func _free_transport(pid: int, cell: Vector2i) -> Unit:
	for u: Unit in units_at(cell):
		if u.owner == pid and GameData.int_of(unit_def(u), "cargo") > cargo_of(u).size():
			return u
	return null


## Cost in twelfths (Unit.MP) of moving from a cell to a neighbor, or -1 if the
## terrain does not allow it. Ignores other units.
func step_cost(u: Unit, from: Vector2i, to: Vector2i) -> int:
	var domain: String = domain_of(u)
	if domain == "air":
		if ash.has(map.wrap_cell(to)):
			return -1
		var ac: City = city_at(to)
		if ac != null and ac.owner != u.owner and not Diplomacy.has_treaty(self, u.owner, ac.owner, "alliance"):
			return -1
		return Unit.MP
	var land: bool = is_land(to)
	var tdef: Dictionary = data.find("terrain", map.terrain_at(to))
	if domain == "sea":
		if not land and bool(tdef.get("deep", false)) and bool(unit_def(u).get("coastal", false)):
			return -1
		if land:
			var c: City = city_at(to)
			return Unit.MP if c != null and c.owner == u.owner else -1
		return Unit.MP
	if not land:
		return Unit.MP if _free_transport(u.owner, to) != null else -1
	if bool(tdef.get("impassable", false)) or NaturalWonders.impassable(self, to):
		return -1
	if is_military(u) and owner_at(to) != owner_at(from) and not Diplomacy.may_enter(self, u.owner, owner_at(to)):
		return -1
	var terrain_cost: int = GameData.int_of(data.find("terrain", map.terrain_at(to)), "move_cost", 1) * Unit.MP
	if not is_land(from):
		return terrain_cost
	var road: int = road_cost(from, to)
	if crosses_river(from, to):
		var cap: int = bridge_cap(from, to)
		if cap < 0:
			# Fording: no road bonus, and stepping into the river costs extra.
			return terrain_cost + (data.rule_int("movement.ford_cost", 1) * Unit.MP if map.has_river(to) else 0)
		if road > 0:
			road = maxi(road, cap)
	if road > 0:
		return mini(road, terrain_cost)
	return terrain_cost


## True when a step goes across a river rather than along it: one of the two
## cells is a river cell and the river does not flow between them.
func crosses_river(from: Vector2i, to: Vector2i) -> bool:
	var a: Vector2i = map.wrap_cell(from)
	var b: Vector2i = map.wrap_cell(to)
	# Mountain streams (small rivers near their source) are stepped over freely.
	var stream: int = data.rule_int("movement.stream_max_size", 2)
	var ra: bool = map.river_size(a) > stream
	var rb: bool = map.river_size(b) > stream
	if not ra and not rb:
		return false
	if map.has_river(a) and map.rivers[a] == b:
		return false
	if map.has_river(b) and map.rivers[b] == a:
		return false
	return true


## Slowest road speed (twelfths) the bridges on a river crossing allow, or -1
## when a river cell of the step has no bridge.
func bridge_cap(from: Vector2i, to: Vector2i) -> int:
	var cap := 0
	for cell: Vector2i in [from, to]:
		if map.river_size(cell) <= data.rule_int("movement.stream_max_size", 2) or city_at(cell) != null:
			continue
		var bid: String = map.improvement_at(cell, "bridge")
		if bid.is_empty():
			return -1
		var max_road: String = str(data.find("improvements", bid).get("max_road", "road"))
		cap = maxi(cap, GameData.int_of(data.find("improvements", max_road), "move_cost", Unit.MP / 3))
	return cap


## Heavy units stop after fording a river (crossing without a bridge).
func fords(u: Unit, from: Vector2i, to: Vector2i) -> bool:
	return domain_of(u) == "land" and is_land(from) and is_land(to) and crosses_river(from, to) and bridge_cap(from, to) < 0


## Move cost of a cell's road in twelfths, 0 without a road. A city counts as a
## dirt road, or as the road leading into it (see road_cost).
func road_move_cost(cell: Vector2i) -> int:
	var rid: String = map.improvement_at(cell, "road")
	if rid.is_empty():
		return Unit.MP / 3 if city_at(cell) != null else 0
	return GameData.int_of(data.find("improvements", rid), "move_cost", Unit.MP / 3)


## Cost of moving along roads between two neighbors (the slower of the two
## roads), or 0 when one of them has no road.
func road_cost(from: Vector2i, to: Vector2i) -> int:
	var a: int = road_move_cost(from)
	var b: int = road_move_cost(to)
	if a <= 0 or b <= 0:
		return 0
	# A city takes the speed of the road that leads into it.
	if city_at(from) != null and not map.improvement_at(to, "road").is_empty():
		a = b
	if city_at(to) != null and not map.improvement_at(from, "road").is_empty():
		b = a
	return maxi(a, b)


## True when a cell can't be passed through (foreign units, enemy cities).
func blocked_for(u: Unit, cell: Vector2i) -> bool:
	for other: Unit in units_at(cell):
		if other.owner != u.owner:
			return true
	var c: City = city_at(cell)
	return c != null and c.owner != u.owner


## Moves a unit one step to an adjacent cell. Attacks or captures when the
## target holds an enemy. Returns "moved", "attacked", "captured", "blocked",
## "no_moves" or "invalid".
func move_unit(uid: int, to: Vector2i) -> String:
	var u: Unit = units.get(uid, null)
	if u == null or game_over:
		return "invalid"
	to = map.wrap_cell(to)
	if map.distance(u.cell, to) != 1:
		return "invalid"
	if u.moves_left <= 0:
		return "no_moves"
	var foreign: Array[Unit] = []
	for other: Unit in units_at(to):
		if other.owner != u.owner and other.transport < 0:
			# Aircraft in flight can only be hit by interceptors.
			if domain_of(other) == "air" and city_at(to) == null and not has_ability(u, "intercept"):
				if domain_of(u) != "air":
					return "blocked"   # cannot share a tile with enemy aircraft overhead
				continue
			foreign.append(other)
	var target_city: City = city_at(to)
	var p: Player = player(u.owner)
	if not foreign.is_empty():
		var enemy: int = foreign[0].owner
		if not p.is_at_war(enemy) or not is_military(u):
			return "blocked"
		if domain_of(u) == "land" and not is_land(to):
			return "blocked"
		if domain_of(u) == "sea" and is_land(to):
			return "blocked"
		if can_capture_at(u, to):
			return _capture_units(u, to, foreign)
		if domain_of(u) == "air" and _sam_shoots_down(u, to):
			return "intercepted"
		if has_ability(u, "nuclear"):
			return nuke(u.id, to)
		return _attack(u, to)
	if domain_of(u) == "air" and target_city != null and target_city.owner != u.owner:
		if has_ability(u, "nuclear") and p.is_at_war(target_city.owner):
			if _sam_shoots_down(u, to):
				return "intercepted"
			return nuke(u.id, to)
		return "blocked"
	if target_city != null and target_city.owner != u.owner:
		if not p.is_at_war(target_city.owner) or not is_military(u) or domain_of(u) != "land":
			return "blocked"
		var cost0: int = step_cost(u, u.cell, to)
		if cost0 < 0:
			return "blocked"
		_spend(u, cost0)
		_place_unit(u, to)
		_capture_city(target_city, u.owner)
		update_visibility(u.owner)
		changed.emit()
		return "captured"
	var cost: int = step_cost(u, u.cell, to)
	if cost < 0:
		return "blocked"
	if u.moves_left < cost and u.moves_left < full_moves(u):
		# Civ 1 rule: a partial move into rough terrain succeeds with a chance.
		if rng.randi_range(1, cost) > u.moves_left:
			u.moves_left = 0
			return "no_moves"
	var from: Vector2i = u.cell
	# Boarding or leaving a ship (aircraft land on carriers on their own).
	if domain_of(u) == "air":
		u.transport = -1
		if city_at(to) == null:
			var carrier: Unit = _carrier_with_room(u.owner, to, u)
			if carrier != null:
				u.transport = carrier.id
	elif domain_of(u) == "land":
		if not is_land(to):
			var ship: Unit = _free_transport(u.owner, to)
			if ship == null:
				return "blocked"
			u.transport = ship.id
		else:
			u.transport = -1
	_spend(u, cost)
	if bool(unit_def(u).get("heavy", false)) and fords(u, from, to):
		u.moves_left = 0
	u.fortified = false
	if u.activity in ["fortify", "build", "sentry"]:
		u.activity = ""
	_place_unit(u, to)
	WatchPosts.on_enter(self, u, to)
	update_visibility(u.owner)
	event.emit("unit_moved", {"unit": u.id, "from": from, "to": to, "owner": u.owner})
	changed.emit()
	return "moved"


## Whether an enemy unit can be taken alive instead of fought: by default
## workers and settlers (abilities listed in rules units.capture.abilities).
func is_capturable(v: Unit) -> bool:
	if is_military(v) or domain_of(v) != "land":
		return false
	for ab: Variant in data.rule("units.capture.abilities", ["found_city", "build_improvements"]):
		if has_ability(v, str(ab)):
			return true
	return false


## True when a land military unit at war would capture every enemy unit on a
## cell by stepping on it: no city there and no armed or other unit guarding them.
func can_capture_at(u: Unit, cell: Vector2i) -> bool:
	if u == null or not bool(data.rule("units.capture.enabled", true)) or not is_military(u) or domain_of(u) != "land":
		return false
	if has_ability(u, "missile") or has_ability(u, "nuclear"):
		return false
	cell = map.wrap_cell(cell)
	if city_at(cell) != null or not is_land(cell):
		return false
	var p: Player = player(u.owner)
	var any := false
	for other: Unit in units_at(cell):
		if other.owner == u.owner or other.transport >= 0:
			continue
		if not p.is_at_war(other.owner) or not is_capturable(other):
			return false
		any = true
	return any


## Takes the workers and settlers on a cell: they join the captor (settlers
## split into the units of rules units.capture.convert, by default a scout and
## workers) and the captor moves in. Bandits scatter them instead.
func _capture_units(u: Unit, to: Vector2i, victims: Array[Unit]) -> String:
	var cost: int = step_cost(u, u.cell, to)
	if cost < 0:
		return "blocked"
	var convert: Dictionary = data.rule("units.capture.convert", {})
	var bandit: bool = player(u.owner).barbarian
	var losers: Array[int] = []
	var taken: Array[String] = []
	for v: Unit in victims:
		var vtype: String = v.type
		if not losers.has(v.owner):
			losers.append(v.owner)
		message(v.owner, "msg_unit_lost_captured", [data_name("units", vtype), civ_key(u.owner)])
		bandit_since.erase(v.id)
		remove_unit(v.id)
		if bandit:
			continue
		var into: Array = convert.get(vtype, [vtype])
		for t: Variant in into:
			if data.find("units", str(t)).is_empty():
				continue
			var nu: Unit = create_unit(str(t), u.owner, to)
			nu.moves_left = 0
			taken.append(str(t))
			if str(t) == vtype:
				message(u.owner, "msg_unit_captured", [data_name("units", vtype)])
			else:
				message(u.owner, "msg_unit_captured_as", [data_name("units", vtype), data_name("units", str(t))])
	_spend(u, cost)
	u.fortified = false
	if u.activity in ["fortify", "build", "sentry"]:
		u.activity = ""
	var from: Vector2i = u.cell
	_place_unit(u, to)
	update_visibility(u.owner)
	event.emit("units_captured", {"unit": u.id, "owner": u.owner, "from": from, "to": to, "losers": losers, "taken": taken})
	for pid: int in losers:
		_check_elimination(pid)
	changed.emit()
	return "captured"


func _spend(u: Unit, cost: int) -> void:
	u.moves_left = maxi(0, u.moves_left - cost)


func _attack(u: Unit, to: Vector2i) -> String:
	var result: Dictionary = Combat.resolve(self, u, to)
	if result.is_empty():
		return "blocked"
	if has_ability(u, "missile") and not (result["killed"] as Array).has(u.id):
		(result["killed"] as Array).append(u.id)
	u.moves_left = maxi(0, u.moves_left - Unit.MP)
	u.fortified = false
	for kid: int in result["killed"]:
		var dead: Unit = units.get(kid, null)
		if dead != null:
			# A bounty for beating bandits.
			var victor: int = int(result["attacker_owner"]) if dead.owner == int(result["defender_owner"]) else int(result["defender_owner"])
			if player(dead.owner).barbarian and not player(victor).barbarian:
				player(victor).gold += data.rule_int("revolts.bounty", 25)
			bandit_since.erase(kid)
			remove_unit(kid)
	var a_owner: int = result["attacker_owner"]
	var d_owner: int = result["defender_owner"]
	var win_name: String = str(result["attacker_type"] if result["winner"] == "attacker" else result["defender_type"])
	var lose_name: String = str(result["defender_type"] if result["winner"] == "attacker" else result["attacker_type"])
	for pid: int in [a_owner, d_owner]:
		message(pid, "msg_combat_win", [data_name("units", win_name), data_name("units", lose_name)])
	GreatPeople.add_points(self, a_owner if result["winner"] == "attacker" else d_owner, "general", data.rule_int("great_people.combat_points", 4))
	event.emit("combat", result)
	_check_elimination(d_owner)
	_check_elimination(a_owner)
	changed.emit()
	return "attacked"


## English name for logs; the UI re-localizes message args that are ids.
func data_name(type_name: String, id: String) -> String:
	return "%s:%s" % [type_name, id]


## Moves a unit along its goto path until it runs out of moves. Returns true when
## the destination was reached.
func continue_goto(uid: int) -> bool:
	var u: Unit = units.get(uid, null)
	while u != null and not u.goto_path.is_empty() and u.moves_left > 0:
		var nxt: Vector2i = u.goto_path[0]
		if blocked_for(u, nxt) and u.goto_path.size() > 1:
			u.goto_path.clear()
			u.activity = ""
			return false
		var res: String = move_unit(uid, nxt)
		if res == "moved" or res == "captured":
			u.goto_path.remove_at(0)
		else:
			if res != "no_moves":
				u.goto_path.clear()
				u.activity = ""
			return false
		u = units.get(uid, null)
	if u != null and u.goto_path.is_empty() and u.activity == "goto":
		u.activity = ""
		return true
	return u != null and u.goto_path.is_empty()


func set_goto(uid: int, target: Vector2i) -> bool:
	var u: Unit = units.get(uid, null)
	if u == null:
		return false
	var path: Array[Vector2i] = Pathfinder.find(self, u, target)
	if path.is_empty():
		return false
	u.goto_path = path
	u.activity = "goto"
	u.fortified = false
	continue_goto(uid)
	return true


func fortify(uid: int) -> void:
	var u: Unit = units.get(uid, null)
	if u != null:
		u.activity = "fortify"
		u.done = true
		changed.emit()


func sentry(uid: int) -> void:
	var u: Unit = units.get(uid, null)
	if u != null:
		u.activity = "sentry"
		u.done = true
		changed.emit()


func skip(uid: int) -> void:
	var u: Unit = units.get(uid, null)
	if u != null:
		u.done = true


func disband(uid: int) -> void:
	remove_unit(uid)
	changed.emit()


## The most advanced unit along the obsoleted_by line that the owner can field,
## or "" when the unit cannot be upgraded.
func upgrade_target(u: Unit) -> String:
	var p: Player = player(u.owner)
	var cur: String = u.type
	var best := ""
	var seen: Dictionary = {}
	while not seen.has(cur):
		seen[cur] = true
		var nxt: String = unit_for_civ(str(data.find("units", cur).get("obsoleted_by", "")), p.civ)
		if nxt.is_empty() or not data.has_item("units", nxt):
			break
		if _tech_ok(p, data.find("units", nxt)):
			best = nxt
		cur = nxt
	return best


func upgrade_cost(u: Unit) -> int:
	var target: String = upgrade_target(u)
	if target.is_empty():
		return 0
	var diff: int = GameData.int_of(data.find("units", target), "cost") - GameData.int_of(unit_def(u), "cost")
	return maxi(data.rule_int("units.upgrade_min_gold", 20), diff * data.rule_int("units.upgrade_gold_per_shield", 2)) * speed_pct() / 100


## Upgrades are made on own territory, with moves left and enough gold.
func can_upgrade(u: Unit) -> bool:
	if u == null or upgrade_target(u).is_empty() or u.moves_left <= 0 or u.transport >= 0:
		return false
	return owner_at(u.cell) == u.owner and player(u.owner).gold >= upgrade_cost(u)


func upgrade_unit(uid: int) -> bool:
	var u: Unit = unit(uid)
	if not can_upgrade(u):
		return false
	var old: String = u.type
	player(u.owner).gold -= upgrade_cost(u)
	u.type = upgrade_target(u)
	u.moves_left = 0
	u.fortified = false
	u.activity = ""
	message(u.owner, "msg_upgraded", ["units:" + old, "units:" + u.type])
	event.emit("upgraded", {"unit": uid, "from": old, "to": u.type, "owner": u.owner})
	changed.emit()
	return true


## Units of the player that still wait for orders this turn.
func units_waiting(pid: int) -> Array[Unit]:
	var out: Array[Unit] = []
	for u: Unit in units_of(pid):
		if u.moves_left > 0 and not u.done and u.activity == "" and u.transport < 0:
			out.append(u)
	return out


# ---------------------------------------------------------------- improvements

func can_build_improvement(u: Unit, imp_id: String) -> bool:
	var imp: Dictionary = data.find("improvements", imp_id)
	if imp.is_empty() or not bool(imp.get("buildable", true)):
		return false
	# Subsea pipes are laid by pipe-laying ships, everything else by workers.
	if not has_ability(u, "lay_pipelines" if bool(imp.get("subsea", false)) else "build_improvements"):
		return false
	var tid: String = map.terrain_at(u.cell)
	if not (imp.get("terrain", []) as Array).has(tid):
		return false
	if bool(imp.get("deep_extraction", false)) and not Deposits.quarry_site(self, u.owner, u.cell):
		return false
	var req: String = str(imp.get("requires_tech", ""))
	if not req.is_empty() and not player(u.owner).knows(req):
		return false
	var own: int = owner_at(u.cell)
	var crosses: bool = Pipelines.is_pipeline(imp) or str(imp["layer"]) == PowerGrid.LINE
	if own != NO_OWNER and own != u.owner and not (crosses and Pipelines.may_cross(self, u.owner, own)):
		return false
	if bool(imp.get("requires_land_neighbor", false)) and not map.neighbors(u.cell).any(func(n: Vector2i) -> bool: return is_land(map.wrap_cell(n))):
		return false
	if city_at(u.cell) != null or not district_id_at(u.cell).is_empty() or map.natural_wonders.has(map.wrap_cell(u.cell)):
		return false
	var current: String = map.improvement_at(u.cell, str(imp["layer"]))
	if current == imp_id:
		return false
	if not Trade.missing(self, u.owner, imp).is_empty():
		return false
	var already: bool = u.activity == "build" and u.build_target == imp_id
	if not already and player(u.owner).gold < GameData.int_of(imp, "gold_cost"):
		return false
	# Roads are upgraded in order: dirt, stone, asphalt, rails.
	if imp["layer"] in ["road", "bridge"] and str(imp.get("upgrades_from", "")) != current:
		return false
	if bool(imp.get("requires_river", false)) and (not map.has_river(u.cell) or map.improvement_at(u.cell, "road").is_empty()):
		return false
	if bool(imp.get("requires_water", false)) and not _has_water_access(u.cell):
		return false
	if imp["layer"] == "terraform" and not LivingMap.can_terraform(self, u.cell, str(imp.get("terraform", ""))):
		return false
	if imp.has("plantation") and not Trade.can_plant(self, u.owner, u.cell, str(imp["plantation"])):
		return false
	return true


func _has_water_access(cell: Vector2i) -> bool:
	if map.has_river(cell) or _fresh_water(cell):
		return true
	for n: Vector2i in map.neighbors(cell):
		if not is_land(n) or map.has_river(n) or city_at(n) != null or _fresh_water(n):
			return true
		var land: String = map.improvement_at(n, "land")
		if not land.is_empty() and bool(data.find("improvements", land).get("requires_water", false)):
			return true
	return false


## Lakes and oases water the land around them.
func _fresh_water(cell: Vector2i) -> bool:
	return bool(data.find("terrain", map.terrain_at(cell)).get("fresh_water", false))


func can_survey(u: Unit) -> bool:
	return u != null and u.moves_left > 0 and not unit_def(u).get("survey", {}).is_empty() and u.transport < 0


## Surveys around a unit for hidden deposits (ends its turn).
func survey(uid: int) -> Array[Vector2i]:
	var u: Unit = units.get(uid, null)
	var found: Array[Vector2i] = []
	if not can_survey(u):
		return found
	found = Deposits.survey(self, u)
	for c: Vector2i in found:
		message(u.owner, "msg_found_deposit", ["resources:" + map.resource_at(c)])
	event.emit("surveyed", {"unit": uid, "owner": u.owner, "found": found.size()})
	changed.emit()
	return found


func start_build(uid: int, imp_id: String) -> bool:
	var u: Unit = units.get(uid, null)
	if u == null or not can_build_improvement(u, imp_id):
		return false
	if not (u.activity == "build" and u.build_target == imp_id):
		player(u.owner).gold -= GameData.int_of(data.find("improvements", imp_id), "gold_cost")
	u.activity = "build"
	u.build_target = imp_id
	u.build_progress = 0
	u.done = true
	changed.emit()
	return true


func _progress_build(u: Unit) -> void:
	var imp: Dictionary = data.find("improvements", u.build_target)
	if imp.is_empty() or not can_build_improvement(u, u.build_target):
		u.activity = ""
		return
	u.build_progress += GameData.int_of(unit_def(u), "work_rate", 1)
	if u.build_progress >= GameData.int_of(imp, "build_turns", 1):
		if imp["layer"] == "terraform":
			LivingMap.terraform(self, u.cell, str(imp.get("terraform", "")), u.owner)
		elif imp.has("plantation"):
			Trade.plant(self, u.cell, str(imp["id"]))
		else:
			map.set_improvement(u.cell, str(imp["layer"]), u.build_target)
			if Pipelines.is_pipeline(imp):
				pipe_version += 1
			PowerGrid.on_built(self, u.cell, imp, u.owner)
			WatchPosts.on_built(self, u.cell, imp, u.owner)
			if imp.get("requires_water", false):
				LivingMap.add_water(self, u.cell, 0.3)
		u.activity = ""
		u.build_target = ""
		u.build_progress = 0
		event.emit("improvement_built", {"cell": u.cell, "id": imp["id"], "owner": u.owner})


# ---------------------------------------------------------------- cities

func can_found_city(u: Unit) -> bool:
	if u == null or not has_ability(u, "found_city") or not is_land(u.cell) or u.transport >= 0:
		return false
	if city_at(u.cell) != null or not district_id_at(u.cell).is_empty() or map.natural_wonders.has(map.wrap_cell(u.cell)):
		return false
	var own: int = owner_at(u.cell)
	if own != NO_OWNER and own != u.owner:
		return false
	var min_d: int = data.rule_int("city.min_distance", 3)
	for cid: int in cities:
		if map.distance((cities[cid] as City).cell, u.cell) < min_d:
			return false
	return true


func found_city(uid: int, city_name: String = "") -> City:
	var u: Unit = units.get(uid, null)
	if not can_found_city(u):
		return null
	var pid: int = u.owner
	var cell: Vector2i = u.cell
	remove_unit(uid)
	var c: City = _create_city(pid, cell, city_name)
	Economy.auto_assign(self, c)
	update_visibility(pid)
	message(pid, "msg_city_founded", [c.name])
	event.emit("city_founded", {"city": c.id, "owner": pid, "cell": cell})
	changed.emit()
	return c


func _create_city(pid: int, cell: Vector2i, city_name: String) -> City:
	var p: Player = player(pid)
	var c := City.new()
	c.id = next_id
	next_id += 1
	c.owner = pid
	c.original_owner = pid
	c.cell = map.wrap_cell(cell)
	c.name = city_name if not city_name.is_empty() else _next_city_name(p)
	c.founded_turn = turn
	c.support = data.rule_int("support.start", 60)
	if capital_of(pid) == null:
		c.buildings.append(palace_id())
	cities[c.id] = c
	_city_cells[c.cell] = c.id
	map.touch(c.cell)
	# A city removes improvements that conflict with its center.
	map.set_improvement(c.cell, "land", "")
	_claim_tiles(c)
	return c


func _next_city_name(p: Player) -> String:
	var names: Array = data.find("civilizations", p.civ).get("city_names", [])
	var used: Dictionary = {}
	for cid: int in cities:
		used[(cities[cid] as City).name] = true
	while p.city_name_index < names.size():
		var n: String = names[p.city_name_index]
		p.city_name_index += 1
		if not used.has(n):
			return n
	p.city_name_index += 1
	return "%s %d" % [GameData.text_of(data.find("civilizations", p.civ), "name", "en"), p.city_name_index]


## Claims unowned tiles within the city's border radius.
func _claim_tiles(c: City) -> void:
	for cell: Vector2i in map.cells_in_radius(c.cell, c.border_radius):
		var i: int = map.index_of(cell)
		if tile_owner[i] == NO_OWNER or (cell == c.cell):
			tile_owner[i] = c.owner
			tile_city[i] = c.id


func _capture_city(c: City, new_owner: int) -> void:
	var old_owner: int = c.owner
	var pal: String = palace_id()
	c.buildings.erase(pal)
	if bool(data.rule("city.capture_shrinks_city", true)):
		c.size -= 1
	if c.size <= 0:
		_destroy_city(c)
		message(old_owner, "msg_city_destroyed", [c.name])
		message(new_owner, "msg_city_destroyed", [c.name])
		_check_elimination(old_owner)
		return
	c.owner = new_owner
	c.production = {}
	c.shields = 0
	c.disorder = false
	c.support = data.rule_int("support.captured", 20)
	c.unrest_turns = 0
	c.captured_turn = turn
	for i: int in tile_city.size():
		if tile_city[i] == c.id:
			tile_owner[i] = new_owner
	for uid: int in units.keys():
		var u: Unit = units[uid]
		if u.home_city == c.id and u.owner == old_owner:
			u.home_city = -1
	var loot: int = player(old_owner).gold * c.size / maxi(1, _total_size(old_owner) + c.size)
	player(old_owner).gold -= loot
	player(new_owner).gold += loot
	Economy.auto_assign(self, c)
	if capital_of(new_owner) == null:
		c.buildings.append(pal)
	if capital_of(old_owner) == null and not cities_of(old_owner).is_empty():
		cities_of(old_owner)[0].buildings.append(pal)
	record(new_owner, "hist_city_captured", [civ_key(new_owner), c.name])
	for pid: int in [old_owner, new_owner]:
		message(pid, "msg_city_captured", [civ_key(new_owner), c.name])
	event.emit("city_captured", {"city": c.id, "from": old_owner, "to": new_owner})
	_check_elimination(old_owner)


## A city in revolt joins another country: no fight, no shrinking; units of the
## old owner standing there move to the nearest free cell or are lost.
## A border tile goes over to the enemy it is loyal to: it joins that
## country's nearest city, and its old city reassigns the citizen.
func _flip_tile(cell: Vector2i, new_owner: int) -> void:
	var old_owner: int = owner_at(cell)
	var old: City = TileLoyalty.city_of(self, cell)
	var best: City = null
	for c: City in cities_of(new_owner):
		if best == null or map.distance(c.cell, cell) < map.distance(best.cell, cell):
			best = c
	if best == null or old == null:
		return
	var i: int = map.index_of(cell)
	tile_owner[i] = new_owner
	tile_city[i] = best.id
	old.worked.erase(cell)
	tile_loyalty[cell] = data.rule_int("tile_loyalty.after_flip", 60)
	tile_pull[cell] = old_owner
	Economy.auto_assign(self, old)
	for pid: int in [old_owner, new_owner]:
		message(pid, "msg_tile_defected", [old.name, civ_key(new_owner)])
	event.emit("tile_defected", {"cell": cell, "from": old_owner, "to": new_owner})
	update_visibility(new_owner)


func _defect(c: City, new_owner: int) -> void:
	var old_owner: int = c.owner
	var pal: String = palace_id()
	c.buildings.erase(pal)
	c.owner = new_owner
	c.production = {}
	c.disorder = false
	c.support = data.rule_int("support.captured", 20)
	c.unrest_turns = 0
	c.captured_turn = turn
	for i: int in tile_city.size():
		if tile_city[i] == c.id:
			tile_owner[i] = new_owner
	for u: Unit in units_at(c.cell):
		if u.owner != old_owner:
			continue
		var moved := false
		for n: Vector2i in map.neighbors(c.cell):
			if is_land(n) and units_at(n).is_empty() and city_at(n) == null:
				_place_unit(u, n)
				moved = true
				break
		if not moved:
			remove_unit(u.id)
	for uid: int in units.keys():
		var u2: Unit = units[uid]
		if u2.home_city == c.id and u2.owner == old_owner:
			u2.home_city = -1
	Economy.auto_assign(self, c)
	if capital_of(new_owner) == null:
		c.buildings.append(pal)
	for pid: int in [old_owner, new_owner]:
		message(pid, "msg_defected", [c.name, civ_key(new_owner)])
	event.emit("city_defected", {"city": c.id, "from": old_owner, "to": new_owner})
	update_visibility(new_owner)
	_check_elimination(old_owner)


func _total_size(pid: int) -> int:
	var n := 0
	for c: City in cities_of(pid):
		n += c.size
	return n


func _destroy_city(c: City) -> void:
	for i: int in tile_city.size():
		if tile_city[i] == c.id:
			tile_city[i] = -1
			tile_owner[i] = NO_OWNER
	for dc: Vector2i in c.districts:
		_district_cells.erase(dc)
	_city_cells.erase(c.cell)
	map.touch(c.cell)
	for b: String in wonders.keys():
		if int(wonders[b]) == c.id:
			wonders.erase(b)
	cities.erase(c.id)
	event.emit("city_destroyed", {"city": c.id, "name": c.name})


## Localized-on-display civ reference for message args.
func civ_key(pid: int) -> String:
	return "civilizations:" + players[pid].civ


## Whether the city can start producing an item now.
func can_produce(c: City, kind: String, id: String) -> bool:
	var p: Player = player(c.owner)
	match kind:
		"unit":
			var ud: Dictionary = data.find("units", id)
			if ud.is_empty() or not _tech_ok(p, ud) or not bool(ud.get("buildable", true)):
				return false
			if not str(ud.get("unique_to", "")).is_empty() and str(ud["unique_to"]) != p.civ:
				return false
			if not Trade.missing(self, c.owner, ud).is_empty():
				return false
			if not str(ud.get("requires_project", "")).is_empty() and not projects_done.has(str(ud["requires_project"])):
				return false
			if (ud.get("abilities", []) as Array).has("nuclear") and Congress.active(self, "ban_nukes"):
				return false
			if unit_for_civ(id, p.civ) != id:
				return false
			var obs: String = unit_for_civ(str(ud.get("obsoleted_by", "")), p.civ)
			if not obs.is_empty() and _tech_ok(p, data.find("units", obs)):
				return false
			if ud.get("domain", "land") == "sea" and not can_launch_ships(c):
				return false
			return true
		"building":
			var bd: Dictionary = data.find("buildings", id)
			if bd.is_empty() or not _tech_ok(p, bd) or c.has_building(id):
				return false
			if not str(bd.get("unique_to", "")).is_empty() and str(bd["unique_to"]) != p.civ:
				return false
			if bool(bd.get("capital", false)):
				return false
			var dist: String = str(bd.get("district", "city_center"))
			if dist != "city_center" and not c.has_district(dist):
				return false
			if bool(bd.get("requires_river", false)) and not map.has_river(c.cell):
				return false
			var req: String = str(bd.get("requires_building", ""))
			if not req.is_empty() and not c.has_building(req):
				return false
			if bool(bd.get("wonder", false)) and wonders.has(id):
				return false
			if bool(bd.get("project", false)) and p.projects.has(id):
				return false
			if not str(bd.get("requires_project", "")).is_empty() and not p.projects.has(str(bd["requires_project"])):
				return false
			if bd.has("tile") and wonder_sites(c, id).is_empty():
				return false
			if Megaprojects.is_megaproject(bd) and not Megaprojects.site_problem(self, c, bd).is_empty():
				return false
			if not Trade.missing(self, c.owner, bd).is_empty():
				return false
			return true
		"district":
			var dd: Dictionary = data.find("districts", id)
			if dd.is_empty() or not bool(dd.get("buildable", true)) or not _tech_ok(p, dd):
				return false
			if c.has_district(id) or _district_in_production(c, id):
				return false
			return not district_sites(c, id).is_empty()
	return false


func _district_in_production(c: City, id: String) -> bool:
	return c.production.get("kind", "") == "district" and c.production.get("id", "") == id


## The civilization's own version of a unit (its unique unit replacing it), or the unit itself.
func unit_for_civ(unit_id: String, civ: String) -> String:
	if unit_id.is_empty():
		return unit_id
	if _unique_cache_data != data:
		_unique_cache.clear()
		for ud: Dictionary in data.all("units"):
			if ud.has("replaces") and ud.has("unique_to"):
				_unique_cache[str(ud["unique_to"]) + ":" + str(ud["replaces"])] = str(ud["id"])
		_unique_cache_data = data
	return str(_unique_cache.get(civ + ":" + unit_id, unit_id))


var _unique_cache: Dictionary = {}
var _trade_cache: Dictionary = {}
var round_reports: Dictionary = {}  # city id -> Economy report from its owner's last end of turn (reused by Support)  # see Trade._cached
var _nw_near: Dictionary = {}     # cell -> { natural wonder id -> neighbor yields } (cache)
var _nw_near_key: int = -1
var _unique_cache_data: GameData = null


## Cells taken by tiled production (districts and wonders being built).
func _reserved_cells() -> Dictionary:
	var out: Dictionary = {}
	for cid: int in cities:
		var c: City = cities[cid]
		if c.production.has("cell"):
			out[c.production["cell"]] = true
	return out


## Tiles where a wonder with a `tile` rule may stand for this city.
func wonder_sites(c: City, wonder_id: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var bd: Dictionary = data.find("buildings", wonder_id)
	var spec: Dictionary = bd.get("tile", {})
	var allowed: Array = spec.get("terrain", [])
	var radius: int = mini(c.border_radius, data.rule_int("city.work_radius", 3))
	var reserved: Dictionary = _reserved_cells()
	for cell: Vector2i in map.cells_in_radius(c.cell, radius):
		if cell == c.cell or tile_city_id(cell) != c.id or not is_land(cell):
			continue
		if not district_id_at(cell).is_empty() or reserved.has(cell):
			continue
		if map.natural_wonders.has(map.wrap_cell(cell)):
			continue
		var tid: String = map.terrain_at(cell)
		if bool(data.find("terrain", tid).get("impassable", false)):
			continue
		if not allowed.is_empty() and not allowed.has(tid):
			continue
		if bool(spec.get("river", false)) and not map.has_river(cell):
			continue
		if bool(spec.get("fresh_water", false)) and not (map.has_river(cell) or _fresh_water(cell)):
			continue
		if bool(spec.get("coastal", false)) and not _next_to_sea(cell):
			continue
		if bool(spec.get("border", false)) and not _on_border(cell, c.owner):
			continue
		var nd: String = str(spec.get("near_district", ""))
		if not nd.is_empty() and not _next_to_district(cell, c, nd):
			continue
		var zones: Array = spec.get("zones", [])
		if not zones.is_empty() and not zones.has(Climate.zone_id(self, cell)):
			continue
		var nt: Array = spec.get("near_terrain", [])
		if not nt.is_empty():
			var ok := false
			for n: Vector2i in map.neighbors(cell):
				if nt.has(map.terrain_at(n)):
					ok = true
			if not ok:
				continue
		out.append(cell)
	return out


func _next_to_sea(cell: Vector2i) -> bool:
	for n: Vector2i in map.neighbors(cell):
		if map.in_bounds(map.wrap_cell(n)) and not is_land(n) and map.terrain_at(n) != "lake":
			return true
	return false


func _on_border(cell: Vector2i, pid: int) -> bool:
	for n: Vector2i in map.neighbors(cell):
		var w: Vector2i = map.wrap_cell(n)
		if map.in_bounds(w) and owner_at(w) != pid:
			return true
	return false


func _next_to_district(cell: Vector2i, c: City, did: String) -> bool:
	for n: Vector2i in map.neighbors(cell):
		if c.districts.get(map.wrap_cell(n), "") == did:
			return true
	return false


## Wonders this city knows how to build but has no fitting tile for.
func wonders_without_site(c: City) -> Array[String]:
	var out: Array[String] = []
	var p: Player = player(c.owner)
	for bd: Dictionary in data.all("buildings"):
		if not bd.has("tile") or wonders.has(bd["id"]) or c.has_building(bd["id"]) or not _tech_ok(p, bd):
			continue
		if wonder_sites(c, bd["id"]).is_empty():
			out.append(str(bd["id"]))
	return out


## Whether a building needs a tile of its own (wonders with a `tile` rule).
func needs_tile(kind: String, id: String) -> bool:
	return kind == "building" and data.find("buildings", id).has("tile")


func _tech_ok(p: Player, item: Dictionary) -> bool:
	var req: String = str(item.get("requires_tech", ""))
	return req.is_empty() or p.knows(req)


func _is_coastal(c: City) -> bool:
	for n: Vector2i in map.neighbors(c.cell):
		if not is_land(n):
			return true
	return false


## Whether the city can build ships: it is on the coast or has a port
## (a harbor district on the water, even when the center itself is inland).
func can_launch_ships(c: City) -> bool:
	return _is_coastal(c) or c.has_district("harbor")


## Where a new unit of the city appears: ships of an inland city with a port
## are launched from the harbor tile.
func unit_spawn_cell(c: City, unit_id: String) -> Vector2i:
	if str(data.find("units", unit_id).get("domain", "land")) == "sea" and not _is_coastal(c) and c.has_district("harbor"):
		return c.district_cell("harbor")
	return c.cell


## Everything the city can produce now: [ { kind, id } ].
func production_options(c: City) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for ud: Dictionary in data.all("units"):
		if can_produce(c, "unit", ud["id"]):
			out.append({"kind": "unit", "id": ud["id"]})
	for dd: Dictionary in data.all("districts"):
		if can_produce(c, "district", dd["id"]):
			out.append({"kind": "district", "id": dd["id"]})
	for bd: Dictionary in data.all("buildings"):
		if can_produce(c, "building", bd["id"]):
			out.append({"kind": "building", "id": bd["id"]})
	return out


## Tiles where a district may be placed for this city.
func district_sites(c: City, district_id: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var dd: Dictionary = data.find("districts", district_id)
	var allowed: Array = dd.get("terrain", [])
	var water: bool = bool(dd.get("water", false))
	var on_river: bool = bool(dd.get("river", false))
	var radius: int = mini(c.border_radius, data.rule_int("city.work_radius", 3))
	for cell: Vector2i in map.cells_in_radius(c.cell, radius):
		if cell == c.cell or tile_city_id(cell) != c.id:
			continue
		if not district_id_at(cell).is_empty() or _reserved_by_production(cell) or map.natural_wonders.has(cell):
			continue
		if is_land(cell) == water:
			continue
		if not allowed.is_empty() and not allowed.has(map.terrain_at(cell)):
			continue
		if water and not _touches_land_of(cell, c):
			continue
		if on_river and not map.has_river(cell):
			continue
		out.append(cell)
	return out


func _touches_land_of(cell: Vector2i, c: City) -> bool:
	for n: Vector2i in map.neighbors(cell):
		if is_land(n) and tile_city_id(n) == c.id:
			return true
	return false


func _reserved_by_production(cell: Vector2i) -> bool:
	for cid: int in cities:
		var c: City = cities[cid]
		if c.production.has("cell") and c.production.get("cell", Vector2i(-9, -9)) == cell:
			return true
	return false


func set_production(cid: int, kind: String, id: String, cell: Vector2i = Vector2i(-1, -1)) -> bool:
	var c: City = cities.get(cid, null)
	if c == null:
		return false
	if kind.is_empty():
		c.production = {}
		changed.emit()
		return true
	var tiled: bool = kind == "district" or needs_tile(kind, id)
	if c.production.get("kind", "") == kind and c.production.get("id", "") == id and (not tiled or c.production.get("cell") == cell):
		return true
	if not can_produce(c, kind, id):
		return false
	if tiled:
		var sites: Array[Vector2i] = district_sites(c, id) if kind == "district" else wonder_sites(c, id)
		if not sites.has(cell):
			return false
		c.production = {"kind": kind, "id": id, "cell": cell}
	else:
		c.production = {"kind": kind, "id": id}
	changed.emit()
	return true


func buy_production(cid: int) -> bool:
	var c: City = cities.get(cid, null)
	if c == null or c.production.is_empty():
		return false
	var item: Dictionary = data.find("buildings", str(c.production["id"]))
	if bool(item.get("wonder", false)) or bool(item.get("project", false)):
		return false
	var price: int = Economy.buy_cost(self, c)
	var p: Player = player(c.owner)
	if price <= 0 or p.gold < price:
		return false
	p.gold -= price
	c.shields = Economy.cost_of(self, str(c.production["kind"]), str(c.production["id"]))
	changed.emit()
	return true


func faith_price(cid: int) -> int:
	var c: City = cities.get(cid, null)
	if c == null or c.production.get("kind", "") != "building":
		return 0
	var item: Dictionary = data.find("buildings", str(c.production["id"]))
	if bool(item.get("wonder", false)) or bool(item.get("project", false)):
		return 0
	var remaining: int = maxi(0, Economy.cost_of(self, "building", str(c.production["id"])) - c.shields)
	return remaining * data.rule_int("religion.faith_buy_per_shield", 2)


func buy_with_faith(cid: int) -> bool:
	var price: int = faith_price(cid)
	var c: City = cities.get(cid, null)
	if c == null or price <= 0 or player(c.owner).faith < price:
		return false
	player(c.owner).faith -= price
	c.shields = Economy.cost_of(self, "building", str(c.production["id"]))
	changed.emit()
	return true


## Toggles whether a citizen works a tile. Freed citizens become specialists.
func toggle_worked(cid: int, cell: Vector2i) -> bool:
	var c: City = cities.get(cid, null)
	if c == null:
		return false
	cell = map.wrap_cell(cell)
	c.auto_assign = false
	if c.worked.has(cell):
		c.worked.erase(cell)
		var sp: String = Economy._best_free_specialist(self, c, Economy.specialist_slots(self, c))
		c.specialists[sp] = int(c.specialists.get(sp, 0)) + 1
		changed.emit()
		return true
	if not Economy.workable_tiles(self, c).has(cell) or tiles_worked_by_others(c).has(cell):
		return false
	if c.idle_citizens() <= 0:
		# Take a citizen back from the specialist with the lowest priority.
		var removed := false
		for sp2: Dictionary in data.all("specialists"):
			var sid: String = sp2["id"]
			if int(c.specialists.get(sid, 0)) > 0:
				c.specialists[sid] = int(c.specialists[sid]) - 1
				if int(c.specialists[sid]) == 0:
					c.specialists.erase(sid)
				removed = true
				break
		if not removed:
			return false
	c.worked.append(cell)
	changed.emit()
	return true


## Moves one citizen into (delta > 0) or out of (delta < 0) a specialist slot.
func change_specialist(cid: int, sp_id: String, delta: int) -> bool:
	var c: City = cities.get(cid, null)
	if c == null:
		return false
	var slots: Dictionary = Economy.specialist_slots(self, c)
	var cur: int = int(c.specialists.get(sp_id, 0))
	if delta > 0:
		if cur >= int(slots.get(sp_id, 0)):
			return false
		if c.idle_citizens() <= 0:
			if c.worked.is_empty():
				# Swap from another specialist kind (entertainers first).
				var moved := false
				for k: String in c.specialists.keys():
					if k != sp_id and int(c.specialists[k]) > 0:
						c.specialists[k] = int(c.specialists[k]) - 1
						if int(c.specialists[k]) == 0:
							c.specialists.erase(k)
						moved = true
						break
				if not moved:
					return false
			else:
				_free_worst_tile(c)
		c.specialists[sp_id] = cur + 1
	else:
		if cur <= 0:
			return false
		c.specialists[sp_id] = cur - 1
		if cur - 1 == 0:
			c.specialists.erase(sp_id)
		# The freed citizen takes the best free tile, if any.
		_work_best_free_tile(c)
	c.auto_assign = false
	changed.emit()
	return true


func _free_worst_tile(c: City) -> void:
	var effects: Array[Dictionary] = Modifiers.city_effects(self, c)
	var worst: int = -1
	var worst_score := 1 << 30
	for i: int in c.worked.size():
		var s: int = Economy.tile_score(Economy.tile_yields(self, c.worked[i], player(c.owner), effects), true)
		if s < worst_score:
			worst_score = s
			worst = i
	if worst >= 0:
		c.worked.remove_at(worst)


func _work_best_free_tile(c: City) -> void:
	var effects: Array[Dictionary] = Modifiers.city_effects(self, c)
	var taken: Dictionary = tiles_worked_by_others(c)
	var best := Vector2i(-1, -1)
	var best_score := -1
	for cell: Vector2i in Economy.workable_tiles(self, c):
		if c.worked.has(cell) or taken.has(cell):
			continue
		var s: int = Economy.tile_score(Economy.tile_yields(self, cell, player(c.owner), effects), true)
		if s > best_score:
			best_score = s
			best = cell
	if best.x >= 0 or best.y >= 0:
		if best_score >= 0 and Economy.workable_tiles(self, c).has(best):
			c.worked.append(best)
			return
	var sp: String = Economy._best_free_specialist(self, c, Economy.specialist_slots(self, c))
	c.specialists[sp] = int(c.specialists.get(sp, 0)) + 1


func set_auto_assign(cid: int, enabled: bool) -> void:
	var c: City = cities.get(cid, null)
	if c != null:
		c.auto_assign = enabled
		if enabled:
			Economy.auto_assign(self, c)
		changed.emit()


# ---------------------------------------------------------------- research and government

## Science a tech costs; with a player, cheaper for each known civilization
## that already has it (knowledge spreads: rules.science.diffusion_pct).
func tech_cost(tech_id: String, pid: int = -1) -> int:
	var base: int = _tech_base_cost(tech_id)
	var p: Player = player(pid)
	if p == null:
		return base
	var knowers := 0
	for other: int in p.met:
		var o: Player = player(other)
		if o != null and o.alive and o.techs.has(tech_id):
			knowers += 1
	var cut: int = mini(data.rule_int("science.diffusion_max_pct", 30), knowers * data.rule_int("science.diffusion_pct", 10))
	return maxi(1, base * (100 - cut) / 100)


func _tech_base_cost(tech_id: String) -> int:
	var t: Dictionary = data.find("techs", tech_id)
	var era_pct: int = int((data.rule("science.era_cost_pct", {}) as Dictionary).get(str(t.get("era", "")), 100))
	return maxi(1, GameData.int_of(t, "cost", 1) * data.rule_int("science.cost_multiplier_pct", 100) / 100 * era_pct / 100 * speed_pct() / 100)


func civic_cost(civic_id: String) -> int:
	var t: Dictionary = data.find("civics", civic_id)
	var era_pct: int = int((data.rule("science.era_cost_pct", {}) as Dictionary).get(str(t.get("era", "")), 100))
	return maxi(1, GameData.int_of(t, "cost", 1) * data.rule_int("culture.cost_multiplier_pct", 100) / 100 * era_pct / 100 * speed_pct() / 100)


func can_research(pid: int, tech_id: String) -> bool:
	var p: Player = player(pid)
	var t: Dictionary = data.find("techs", tech_id)
	if t.is_empty() or p.knows(tech_id):
		return false
	for r: String in t.get("requires", []):
		if not p.knows(r):
			return false
	return true


func available_techs(pid: int) -> Array[String]:
	var out: Array[String] = []
	for t: Dictionary in data.all("techs"):
		if can_research(pid, t["id"]):
			out.append(t["id"])
	return out


func set_research(pid: int, tech_id: String) -> bool:
	if not can_research(pid, tech_id):
		return false
	player(pid).research = tech_id
	changed.emit()
	return true


## Unknown techs needed to reach a tech (itself included), prerequisites first.
func tech_path(pid: int, tech_id: String) -> Array[String]:
	var out: Array[String] = []
	_collect_path(player(pid), tech_id, out, "techs")
	return out


## Unadopted civics needed to reach a civic (itself included), prerequisites first.
func civic_path(pid: int, civic_id: String) -> Array[String]:
	var out: Array[String] = []
	_collect_path(player(pid), civic_id, out, "civics")
	return out


func _collect_path(p: Player, id: String, out: Array[String], kind: String) -> void:
	var known: Dictionary = p.techs if kind == "techs" else p.civics
	if known.has(id) or out.has(id):
		return
	for r: String in data.find(kind, id).get("requires", []):
		_collect_path(p, r, out, kind)
	out.append(id)


## Researches toward a far tech: the first available prerequisite now, the rest
## automatically as each one is discovered.
func set_research_goal(pid: int, tech_id: String) -> bool:
	var path: Array[String] = tech_path(pid, tech_id)
	if path.is_empty():
		return false
	var p: Player = player(pid)
	for t: String in path:
		if can_research(pid, t):
			p.research = t
			p.research_goal = tech_id if t != tech_id else ""
			changed.emit()
			return true
	return false


func _next_toward_goal(p: Player) -> void:
	if p.research_goal.is_empty() or p.knows(p.research_goal):
		p.research_goal = ""
		return
	for t: String in tech_path(p.id, p.research_goal):
		if can_research(p.id, t):
			p.research = t
			if t == p.research_goal:
				p.research_goal = ""
			return


func can_adopt_civic(pid: int, civic_id: String) -> bool:
	var p: Player = player(pid)
	var t: Dictionary = data.find("civics", civic_id)
	if t.is_empty() or p.civics.has(civic_id):
		return false
	for r: String in t.get("requires", []):
		if not p.civics.has(r):
			return false
	return true


func available_civics(pid: int) -> Array[String]:
	var out: Array[String] = []
	for t: Dictionary in data.all("civics"):
		if can_adopt_civic(pid, t["id"]):
			out.append(t["id"])
	return out


func set_civic(pid: int, civic_id: String) -> bool:
	if not can_adopt_civic(pid, civic_id):
		return false
	player(pid).civic = civic_id
	changed.emit()
	return true


func max_rate(pid: int) -> int:
	return GameData.int_of(data.find("governments", player(pid).government), "max_rate", 60)


## Sets the science and luxury rates (percent); taxes get the rest.
func set_rates(pid: int, science: int, luxury: int) -> bool:
	var p: Player = player(pid)
	var mx: int = max_rate(pid)
	var step: int = maxi(1, data.rule_int("economy.rate_step", 10))
	science = clampi(science / step * step, 0, mx)
	luxury = clampi(luxury / step * step, 0, mx)
	if science + luxury > 100 or 100 - science - luxury > maxi(mx, 0) and mx > 0:
		return false
	p.science_rate = science
	p.luxury_rate = luxury
	changed.emit()
	return true


func _clamp_rates(p: Player) -> void:
	var mx: int = max_rate(p.id)
	p.science_rate = mini(p.science_rate, mx)
	p.luxury_rate = mini(p.luxury_rate, mx)
	while 100 - p.science_rate - p.luxury_rate > mx and mx > 0:
		if p.science_rate < mx:
			p.science_rate += 10
		else:
			p.luxury_rate += 10


func available_governments(pid: int) -> Array[String]:
	var out: Array[String] = []
	var p: Player = player(pid)
	for g: Dictionary in data.all("governments"):
		if not bool(g.get("selectable", true)):
			continue
		if _tech_ok(p, g) and (str(g.get("requires_civic", "")).is_empty() or p.civics.has(str(g["requires_civic"]))):
			out.append(g["id"])
	return out


## Starts a revolution: anarchy first, then the new government.
func change_government(pid: int, gov_id: String) -> bool:
	var p: Player = player(pid)
	if not available_governments(pid).has(gov_id) or gov_id == p.government or p.anarchy_turns > 0:
		return false
	var turns: int = data.rule_int("government.anarchy_turns", 2)
	p.target_government = gov_id
	if turns <= 0:
		_set_government(p, gov_id)
	else:
		p.anarchy_turns = turns
		p.government = str(data.rule("government.anarchy", "anarchy"))
		_clamp_rates(p)
		message(pid, "msg_anarchy", [civ_key(pid)])
		event.emit("anarchy", {"player": pid})
	changed.emit()
	return true


func _set_government(p: Player, gov_id: String) -> void:
	p.government = gov_id
	p.target_government = ""
	p.anarchy_turns = 0
	p.policy_free = true
	Policies.prune(self, p.id)
	StatePolicy.clamp_all(self, p.id)
	_clamp_rates(p)
	if p.science_rate + p.luxury_rate == 0:
		p.science_rate = mini(max_rate(p.id), data.rule_int("economy.default_science_rate", 50))
	message(p.id, "msg_government", [civ_key(p.id), "governments:" + gov_id])
	event.emit("government", {"player": p.id, "government": gov_id})


# ---------------------------------------------------------------- religion

func holy_site_district() -> String:
	for d: Dictionary in data.all("districts"):
		for e: Dictionary in d.get("effects", []):
			if e.get("kind", "") == "religion_pressure":
				return d["id"]
	return "holy_site"


func can_found_religion(pid: int, prophet: bool = false) -> bool:
	var p: Player = player(pid)
	if not p.religion.is_empty() or p.faith < data.rule_int("religion.found_cost", 40):
		return false
	return _holy_city_candidate(pid, prophet) != null


## A city with a holy site; a great prophet may found in the capital instead.
func _holy_city_candidate(pid: int, prophet: bool = false) -> City:
	var hs: String = holy_site_district()
	for c: City in cities_of(pid):
		if c.has_district(hs):
			return c
	if prophet:
		var cap: City = capital_of(pid)
		if cap != null:
			return cap
		var cs: Array[City] = cities_of(pid)
		return cs[0] if not cs.is_empty() else null
	return null


func found_religion(pid: int, founder_belief: String, follower_belief: String, prophet: bool = false) -> bool:
	if not can_found_religion(pid, prophet):
		return false
	var fb: Dictionary = data.find("beliefs", founder_belief)
	var wb: Dictionary = data.find("beliefs", follower_belief)
	if fb.get("kind", "") != "founder" or wb.get("kind", "") != "follower":
		return false
	for rid: String in religions:
		if (religions[rid]["beliefs"] as Array).has(founder_belief) or (religions[rid]["beliefs"] as Array).has(follower_belief):
			return false
	var p: Player = player(pid)
	var holy: City = _holy_city_candidate(pid, prophet)
	var rel_id: String = "rel_%s" % p.civ
	religions[rel_id] = {"founder": pid, "beliefs": [founder_belief, follower_belief], "holy_city": holy.id,
		"slots": data.rule_int("religion.open_at_founding", 2)}
	p.religion = rel_id
	p.faith -= data.rule_int("religion.found_cost", 40)
	holy.religion = rel_id
	holy.pressure[rel_id] = data.rule_int("religion.convert_threshold", 20)
	message(pid, "msg_religion", [civ_key(pid), "religion:" + rel_id])
	event.emit("religion_founded", {"player": pid, "religion": rel_id})
	changed.emit()
	return true


## Beliefs not taken by any religion yet, by kind.
func free_beliefs(kind: String) -> Array[String]:
	var taken: Dictionary = {}
	for rid: String in religions:
		for b: String in religions[rid]["beliefs"]:
			taken[b] = true
	var out: Array[String] = []
	for b2: Dictionary in data.all("beliefs"):
		if b2["kind"] == kind and not taken.has(b2["id"]):
			out.append(b2["id"])
	return out


func _spread_religions() -> void:
	var radius: int = data.rule_int("religion.spread_radius", 6)
	var base: int = data.rule_int("religion.base_pressure", 1)
	var holy_bonus: int = data.rule_int("religion.holy_city_pressure", 3)
	var extra_radius: Dictionary = {}
	for rid0: String in religions:
		extra_radius[rid0] = Religion.founder_total(self, rid0, "spread_radius")
	var emitters: Array = []
	for cid: int in cities:
		var c: City = cities[cid]
		if c.religion.is_empty():
			continue
		var p: int = base + Modifiers.total(Modifiers.city_effects(self, c), "religion_pressure")
		if religions.has(c.religion) and int(religions[c.religion]["holy_city"]) == c.id:
			p += holy_bonus
		emitters.append([c, p])
	for e: Array in emitters:
		var src: City = e[0]
		var r: int = radius + int(extra_radius.get(src.religion, 0))
		for cid2: int in cities:
			var t: City = cities[cid2]
			if t == src or map.distance(t.cell, src.cell) > r:
				continue
			var add: int = int(e[1]) * Religion.shield_pct(self, t, src.religion) / 100
			t.pressure[src.religion] = int(t.pressure.get(src.religion, 0)) + add
	for cid3: int in cities:
		check_conversion(cities[cid3])


## Converts a city to the religion with the most pressure once it leads clearly.
## Holy cities keep their faith.
func check_conversion(c2: City) -> void:
	var threshold: int = data.rule_int("religion.convert_threshold", 20)
	var best: String = ""
	var best_p := 0
	for rid: String in c2.pressure:
		if int(c2.pressure[rid]) > best_p:
			best_p = int(c2.pressure[rid])
			best = rid
	if best.is_empty() or best == c2.religion or best_p < threshold:
		return
	if not c2.religion.is_empty() and religions.has(c2.religion) and int(religions[c2.religion]["holy_city"]) == c2.id:
		return
	var cur_p: int = int(c2.pressure.get(c2.religion, 0))
	if c2.religion.is_empty() or best_p > cur_p + threshold / 2:
		c2.religion = best
		message(c2.owner, "msg_converted", [c2.name, "religion:" + best])
		event.emit("converted", {"city": c2.id, "religion": best})


func religion_name(rel_id: String, lang: String) -> String:
	if not religions.has(rel_id):
		return ""
	var pid: int = int(religions[rel_id]["founder"])
	var civ_name_: String = GameData.text_of(data.find("civilizations", players[pid].civ), "name", lang)
	return data.ui("rel_name", lang) % civ_name_


# ---------------------------------------------------------------- diplomacy

func meet(a: int, b: int) -> void:
	if a == b or player(a).met.has(b) or player(a).barbarian or player(b).barbarian:
		return
	player(a).met[b] = true
	player(b).met[a] = true
	message(a, "msg_met", [civ_key(b), "leader:" + players[b].civ])
	message(b, "msg_met", [civ_key(a), "leader:" + players[a].civ])
	event.emit("met", {"a": a, "b": b})


static func _int_items(items: Array) -> Array:
	var out: Array = []
	for it: Dictionary in items:
		var d2: Dictionary = it.duplicate()
		if d2.has("amount"):
			d2["amount"] = int(d2["amount"])
		if str(d2.get("kind", "")) == "city":
			d2["id"] = int(d2["id"])
		out.append(d2)
	return out


func declare_war(a: int, b: int) -> bool:
	if a == b or player(a).is_at_war(b) or not player(a).met.has(b):
		return false
	if Diplomacy.has_treaty(self, a, b, "alliance"):
		return false
	player(a).at_war[b] = turn
	player(b).at_war[a] = turn
	peace_offers.erase(a)
	peace_offers.erase(b)
	record(a, "hist_war", [civ_key(a), civ_key(b)])
	for pid: int in [a, b]:
		message(pid, "msg_war", [civ_key(a), civ_key(b)])
	event.emit("war", {"a": a, "b": b})
	Diplomacy.on_war(self, a, b)
	changed.emit()
	return true


# ---------------------------------------------------------------- aircraft

## Where aircraft may land: own (or allied) cities, airfields and carriers with room,
## unless volcanic ash covers the tile. With `plane` a ship counts only when that
## plane is aboard it (carriers take light planes, submarines missiles).
func is_air_base(cell: Vector2i, pid: int, plane: Unit = null) -> bool:
	cell = map.wrap_cell(cell)
	if ash.has(cell):
		return false
	var c: City = city_at(cell)
	if c != null and (c.owner == pid or Diplomacy.has_treaty(self, pid, c.owner, "alliance")):
		return true
	var imp: Dictionary = data.find("improvements", map.improvement_at(cell, "land"))
	if bool(imp.get("air_base", false)) and (owner_at(cell) == pid or owner_at(cell) < 0):
		return true
	for u: Unit in units_at(cell):
		if u.owner == pid and (has_ability(u, "carrier") or has_ability(u, "missile_carrier")):
			if plane == null or plane.transport == u.id:
				return true
	return false


## Whether the ship can take this aircraft aboard: carriers take light planes
## (ability carrier_based), missile carriers (submarines) take missiles.
func can_carry_plane(ship: Unit, plane: Unit) -> bool:
	if has_ability(plane, "missile"):
		return has_ability(ship, "missile_carrier")
	return has_ability(ship, "carrier") and has_ability(plane, "carrier_based")


## At the end of a turn aircraft away from a base burn a turn of fuel and are
## lost when it runs out; ash brings down aircraft caught in it.
func _air_fuel(pid: int) -> void:
	for u: Unit in units_of(pid):
		if domain_of(u) != "air":
			continue
		if ash.has(map.wrap_cell(u.cell)) and rng.randi_range(1, 100) <= 50:
			message(pid, "msg_air_ash", ["units:" + u.type])
			event.emit("air_lost", {"unit": u.id, "owner": pid})
			remove_unit(u.id)
			continue
		if is_air_base(u.cell, pid, u):
			u.fuel = GameData.int_of(unit_def(u), "fuel", 1)
			continue
		if u.fuel < 0:
			u.fuel = GameData.int_of(unit_def(u), "fuel", 1)
		u.fuel -= 1
		if u.fuel <= 0:
			message(pid, "msg_air_crashed", ["units:" + u.type])
			event.emit("air_lost", {"unit": u.id, "owner": pid})
			remove_unit(u.id)


## An enemy SAM battery on or next to the target may shoot an aircraft or
## missile down before it strikes (rules.units.sam_pct).
func _sam_shoots_down(u: Unit, target: Vector2i) -> bool:
	if has_ability(u, "stealth"):
		return false
	for c: Vector2i in map.cells_in_radius(target, 1):
		for s: Unit in units_at(c):
			if s.owner != u.owner and player(u.owner).is_at_war(s.owner) and has_ability(s, "sam"):
				if rng.randi_range(1, 100) <= data.rule_int("units.sam_pct", 50):
					message(u.owner, "msg_shot_down", ["units:" + u.type])
					message(s.owner, "msg_we_shot_down", ["units:" + u.type])
					event.emit("air_lost", {"unit": u.id, "owner": u.owner})
					remove_unit(u.id)
					changed.emit()
					return true
				return false
	return false


## Paratroopers in an own city may drop onto free land within their range.
func can_paradrop(u: Unit, cell: Vector2i) -> bool:
	if u == null or not has_ability(u, "paradrop") or u.moves_left <= 0:
		return false
	var c: City = city_at(u.cell)
	if c == null or c.owner != u.owner:
		return false
	cell = map.wrap_cell(cell)
	var d: int = map.distance(u.cell, cell)
	if d < 2 or d > GameData.int_of(unit_def(u), "drop_range", 8) or not is_land(cell) or ash.has(cell):
		return false
	if city_at(cell) != null or not units_at(cell).is_empty() or NaturalWonders.impassable(self, cell):
		return false
	return not bool(data.find("terrain", map.terrain_at(cell)).get("impassable", false))


func paradrop(uid: int, cell: Vector2i) -> bool:
	var u: Unit = unit(uid)
	if not can_paradrop(u, cell):
		return false
	_place_unit(u, map.wrap_cell(cell))
	u.moves_left = 0
	u.fortified = false
	u.activity = ""
	update_visibility(u.owner)
	event.emit("unit_moved", {"unit": u.id, "from": cell, "to": cell, "owner": u.owner})
	changed.emit()
	return true


## Submarines are hidden from other players unless they are right next to them.
## Cities of a player with an airlift building (airport).
func airlift_cities(pid: int) -> Array[City]:
	var out: Array[City] = []
	for c: City in cities_of(pid):
		for b: String in c.buildings:
			if bool(data.find("buildings", b).get("airlift", false)):
				out.append(c)
				break
	return out


## A land unit that has not moved this turn flies from a city with an airport to
## another one of the owner's.
func can_airlift(u: Unit, cid: int = -1) -> bool:
	if u == null or domain_of(u) != "land" or u.transport >= 0 or u.moves_left < full_moves(u) or u.moves_left <= 0:
		return false
	var here: City = city_at(u.cell)
	if here == null or here.owner != u.owner:
		return false
	var bases: Array[City] = airlift_cities(u.owner)
	if not bases.has(here):
		return false
	if cid < 0:
		return bases.size() > 1
	var to: City = city(cid)
	return to != null and to != here and bases.has(to)


func airlift(uid: int, cid: int) -> bool:
	var u: Unit = units.get(uid, null)
	if not can_airlift(u, cid):
		return false
	var to: City = city(cid)
	var from: Vector2i = u.cell
	_place_unit(u, to.cell)
	u.moves_left = 0
	u.fortified = false
	u.activity = ""
	u.goto_path.clear()
	update_visibility(u.owner)
	event.emit("airlifted", {"unit": uid, "owner": u.owner, "from": from, "to": to.cell})
	changed.emit()
	return true


func unit_seen_by(u: Unit, pid: int) -> bool:
	if u.owner == pid or not has_ability(u, "submerged"):
		return true
	for c: Vector2i in map.cells_in_radius(u.cell, 1):
		if city_at(c) != null and city_at(c).owner == pid:
			return true
		for o: Unit in units_at(c):
			if o.owner == pid:
				return true
	return false


# ---------------------------------------------------------------- energy

## Energy of a city: [supply, demand] from buildings, districts, gas and power
## plants (on its land or shared over the power-line grid, see PowerGrid).
func city_power(c: City) -> Array:
	var base: Array = base_power(c)
	return [int(base[0]) + PowerGrid.city_power(self, c), int(base[1])]


## Energy of a city without tile power plants: [supply, demand].
func base_power(c: City) -> Array:
	var supply := 0
	var demand := 0
	for b: String in c.buildings:
		var pw: int = GameData.int_of(data.find("buildings", b), "power")
		if pw > 0:
			supply += pw
		else:
			demand -= pw
	for dc: Vector2i in c.districts:
		supply += maxi(0, GameData.int_of(data.find("districts", str(c.districts[dc])), "power"))
	supply += Pipelines.city_power(self, c)
	return [supply, demand]


func city_powered(c: City) -> bool:
	var pw: Array = city_power(c)
	return int(pw[1]) > 0 and int(pw[0]) >= int(pw[1])


# ---------------------------------------------------------------- projects and nuclear weapons

func _project_done_by(id: String, pid: int) -> bool:
	for c: City in cities_of(pid):
		if c.has_building(id):
			return true
	return projects_done.get(id, -1) == pid


## One-off effects of finished buildings and projects (on_built).
func _on_built(c: City, bd: Dictionary) -> void:
	var p: Player = player(c.owner)
	match str(bd.get("on_built", "")):
		"reveal_map":
			for i: int in p.visibility.size():
				if p.visibility[i] == Player.VIS_UNKNOWN:
					p.visibility[i] = Player.VIS_EXPLORED
			for o: Player in players:
				if o.id != c.owner and not o.barbarian and o.alive:
					meet(c.owner, o.id)
			message(c.owner, "msg_map_revealed", [])
		"reveal_deposits":
			var maxd: int = data.rule_int("resources.max_depth", 3)
			for cell: Vector2i in map.resources:
				if owner_at(cell) == c.owner:
					p.discovered[cell] = true
					p.surveyed[cell] = maxd
					if map.deposits.has(cell):
						map.deposits[cell]["depth"] = 0
			for i2: int in tile_owner.size():
				if tile_owner[i2] == c.owner:
					p.surveyed[map.cell_of(i2)] = maxd
			message(c.owner, "msg_deposits_revealed", [])
		"enable_nukes":
			message(-1, "msg_nukes_enabled", [civ_key(c.owner)])


func _carrier_with_room(pid: int, cell: Vector2i, plane: Unit = null) -> Unit:
	for s: Unit in units_at(cell):
		var takes: bool = has_ability(s, "carrier") if plane == null else can_carry_plane(s, plane)
		if s.owner == pid and takes:
			var used := 0
			for cg: Unit in cargo_of(s):
				if domain_of(cg) == "air":
					used += 1
			if used < GameData.int_of(unit_def(s), "air_cargo", 0):
				return s
	return null


## A nuclear strike on a tile: every unit within one tile dies, cities lose
## half their people, improvements burn, the land is poisoned for years and the
## whole world turns against the attacker.
func nuke(uid: int, target: Vector2i) -> String:
	var u: Unit = unit(uid)
	if u == null:
		return "invalid"
	var attacker: int = u.owner
	remove_unit(uid)
	# Missile defense of a city near the target shoots it down.
	for dc: City in cities.values():
		if dc.owner == attacker:
			continue
		for b: String in dc.buildings:
			var shield: int = GameData.int_of(data.find("buildings", b), "missile_shield")
			if shield > 0 and map.distance(dc.cell, target) <= shield:
				message(attacker, "msg_missile_shot_down", [dc.name])
				message(dc.owner, "msg_missile_shot_down", [dc.name])
				event.emit("missile_intercepted", {"owner": attacker, "city": dc.id})
				changed.emit()
				return "intercepted"
	var radius: int = data.rule_int("nuclear.radius", 1)
	var turns: int = data.rule_int("nuclear.fallout_turns", 20)
	for c: Vector2i in map.cells_in_radius(target, radius):
		if not map.in_bounds(c):
			continue
		for v: Unit in units_at(c):
			remove_unit(v.id)
		var city: City = city_at(c)
		if city != null:
			city.size = maxi(1, city.size / 2)
			_after_size_change(city)
		for layer: String in map.improvements_at(c).keys():
			map.set_improvement(c, layer, "")
		if is_land(c):
			fallout[c] = turns
			if map.has_soils():
				map.fertility[map.index_of(c)] = maxf(0.0, map.fertility[map.index_of(c)] - 30.0)
		map.touch(c)
	emissions += float(data.rule_int("nuclear.emissions", 300))
	for o: Player in players:
		if o.id != attacker and not o.barbarian and o.alive:
			Diplomacy.remember(self, o.id, attacker, "nuked", -data.rule_int("nuclear.attitude", 40), data.rule_int("nuclear.memory_turns", 100))
	message(-1, "msg_nuked", [civ_key(attacker)])
	record(attacker, "hist_nuke", [civ_key(attacker)])
	event.emit("nuke", {"owner": attacker, "cell": target})
	changed.emit()
	return "attacked"


## Hands a city to another player by treaty.
func transfer_city(c: City, new_owner: int) -> void:
	_defect(c, new_owner)


func make_peace(a: int, b: int) -> void:
	if not player(a).is_at_war(b):
		return
	player(a).at_war.erase(b)
	player(b).at_war.erase(a)
	player(a).peace_since[b] = turn
	player(b).peace_since[a] = turn
	peace_offers.erase(a)
	peace_offers.erase(b)
	for pid: int in [a, b]:
		message(pid, "msg_peace", [civ_key(a), civ_key(b)])
	event.emit("peace", {"a": a, "b": b})
	changed.emit()


## Military strength used by diplomacy and the AI.
func military_strength(pid: int) -> int:
	var s := 0
	for u: Unit in units_of(pid):
		var ud: Dictionary = unit_def(u)
		s += GameData.int_of(ud, "attack") + GameData.int_of(ud, "defense")
	return s + cities_of(pid).size() * 2


## Asks player b for peace on behalf of a. AI players decide at once; a human
## gets an offer to answer later. Returns true when peace was made.
func propose_peace(a: int, b: int) -> bool:
	if not player(a).is_at_war(b):
		return false
	var pb: Player = player(b)
	if pb.human:
		peace_offers[a] = b
		event.emit("peace_offer", {"from": a, "to": b})
		return false
	var war_turns: int = turn - int(pb.at_war.get(a, turn))
	var weaker: bool = military_strength(b) < military_strength(a)
	if weaker or war_turns >= data.rule_int("ai.peace_after_turns", 15):
		make_peace(a, b)
		return true
	message(a, "dip_peace_refused", [civ_key(b)])
	return false


func answer_peace_offer(from: int, accept: bool) -> void:
	if not peace_offers.has(from):
		return
	var to: int = peace_offers[from]
	peace_offers.erase(from)
	if accept:
		make_peace(from, to)


# ---------------------------------------------------------------- visibility

func update_visibility(pid: int) -> void:
	var p: Player = player(pid)
	var vis: PackedByteArray = p.visibility
	if p.visible_cells.is_empty() and not p.visibility.is_empty():
		# First call after loading: downgrade the whole map once.
		for i: int in vis.size():
			if vis[i] == Player.VIS_VISIBLE:
				vis[i] = Player.VIS_EXPLORED
	for i2: int in p.visible_cells:
		vis[i2] = Player.VIS_EXPLORED
	var now_visible := PackedInt32Array()
	var unit_r: int = data.rule_int("vision.unit_radius", 1)
	var high_r: int = data.rule_int("vision.elevated_radius", 2)
	var high: Array = data.rule("vision.elevated_terrain", [])
	var city_r: int = data.rule_int("vision.city_radius", 2)
	var seen_units: Dictionary = {}
	for uid: int in units:
		var u: Unit = units[uid]
		if u.owner != pid:
			continue
		var own_r: int = GameData.int_of(unit_def(u), "vision", unit_r)
		var r: int = maxi(own_r, high_r if high.has(map.terrain_at(u.cell)) else unit_r)
		for c: Vector2i in map.cells_in_radius(u.cell, r):
			var idx: int = map.index_of(c)
			if vis[idx] != Player.VIS_VISIBLE:
				vis[idx] = Player.VIS_VISIBLE
				now_visible.append(idx)
	for cid: int in cities:
		var cc: City = cities[cid]
		if cc.owner != pid:
			continue
		for c2: Vector2i in map.cells_in_radius(cc.cell, maxi(city_r, cc.border_radius)):
			var idx2: int = map.index_of(c2)
			if vis[idx2] != Player.VIS_VISIBLE:
				vis[idx2] = Player.VIS_VISIBLE
				now_visible.append(idx2)
	WatchPosts.reveal(self, pid, vis, now_visible)
	p.visibility = vis
	NaturalWonders.on_seen(self, p, now_visible)
	p.visible_cells = now_visible
	Deposits.discover_visible(self, pid, now_visible)
	# Meeting other civilizations (skip once everyone alive is met).
	if p.met.size() < alive_players().size() - 1:
		for uid2: int in units:
			var o: Unit = units[uid2]
			if o.owner != pid and not p.met.has(o.owner) and vis[map.index_of(o.cell)] == Player.VIS_VISIBLE:
				seen_units[o.owner] = true
		for cid2: int in cities:
			var oc: City = cities[cid2]
			if oc.owner != pid and not p.met.has(oc.owner) and vis[map.index_of(oc.cell)] == Player.VIS_VISIBLE:
				seen_units[oc.owner] = true
		for other: int in seen_units:
			meet(pid, other)


func is_visible(pid: int, cell: Vector2i) -> bool:
	return player(pid).visibility[map.index_of(cell)] == Player.VIS_VISIBLE


func is_explored(pid: int, cell: Vector2i) -> bool:
	return player(pid).visibility[map.index_of(cell)] != Player.VIS_UNKNOWN


# ---------------------------------------------------------------- turns

## Starts the first turn of the first living player.
func start_game() -> void:
	current = 0
	_begin_player_turn(current)
	_run_ai_until_human()


## Ends the current player's turn and runs AI players until a human must move
## (or a full round passed when there are no humans).
func end_turn() -> void:
	if game_over:
		return
	_end_player_turn(current)
	_advance()
	_run_ai_until_human()


func _advance() -> void:
	var guard := 0
	while not game_over:
		current += 1
		if current >= players.size():
			current = 0
			_end_round()
			if game_over:
				return
		if players[current].alive:
			_begin_player_turn(current)
			return
		guard += 1
		if guard > players.size() * 2:
			return


func _run_ai_until_human() -> void:
	var steps := 0
	var has_human := false
	for p: Player in players:
		if p.human and p.alive:
			has_human = true
	while not game_over and not players[current].human:
		if ai != null:
			ai.call("play_turn", self, players[current])
		_end_player_turn(current)
		steps += 1
		if not has_human and steps >= alive_players().size():
			_advance()
			return
		_advance()


func _begin_player_turn(pid: int) -> void:
	var p: Player = player(pid)
	for u: Unit in units_of(pid):
		u.moves_left = full_moves(u)
		u.done = false
		if domain_of(u) == "air" and is_air_base(u.cell, pid, u):
			u.fuel = GameData.int_of(unit_def(u), "fuel", 1)
		if u.activity == "fortify":
			u.fortified = true
		elif u.activity == "build":
			_progress_build(u)
		elif u.activity == "sentry" and _enemy_near(u):
			u.activity = ""
	if p.anarchy_turns > 0:
		p.anarchy_turns -= 1
		if p.anarchy_turns == 0 and not p.target_government.is_empty():
			_set_government(p, p.target_government)
	update_visibility(pid)
	WatchPosts.update(self, pid)
	# Units with a goto order keep walking at the start of the turn.
	for u2: Unit in units_of(pid):
		if u2.activity == "goto" and units.has(u2.id):
			continue_goto(u2.id)
	if p.human:
		Automation.run(self, pid)
	event.emit("turn_started", {"player": pid})
	changed.emit()


func _enemy_near(u: Unit) -> bool:
	for c: Vector2i in map.cells_in_radius(u.cell, 2):
		if has_enemy_unit(c, u.owner):
			return true
	return false


## Cities grow and build, research and culture advance, gold is paid.
func _end_player_turn(pid: int) -> void:
	var p: Player = player(pid)
	if not p.alive:
		return
	p.policy_free = false
	_air_fuel(pid)
	var science := 0
	var culture := 0
	var faith := 0
	var gold := 0
	var base_effects: Array[Dictionary] = Modifiers.player_effects(self, p)
	for c: City in cities_of(pid):
		var effects: Array[Dictionary] = Modifiers.city_effects(self, c, base_effects)
		var rep: Dictionary = Economy.compute(self, c, effects)
		round_reports[c.id] = rep
		var totals: Dictionary = rep["totals"]
		science += int(totals["science"])
		culture += int(totals["culture"])
		faith += int(totals["faith"])
		gold += int(totals["gold"])
		var was_disorder: bool = c.disorder
		c.disorder = bool(rep["disorder"])
		if c.disorder and not was_disorder:
			message(pid, "msg_disorder", [c.name])
			event.emit("disorder", {"city": c.id})
		for gone: String in Deposits.deplete(self, c):
			message(pid, "msg_depleted", ["resources:" + gone, c.name])
			event.emit("depleted", {"city": c.id, "resource": gone, "owner": pid})
		_grow_city(c, rep, effects)
		if cities.has(c.id):
			_produce(c, rep, effects)
			_city_culture(c, int(totals["culture"]))
	# Building upkeep.
	for c2: City in cities_of(pid):
		for b: String in c2.buildings:
			gold -= GameData.int_of(data.find("buildings", b), "upkeep")
	p.gold += gold
	while p.gold < 0:
		if not _sell_building(p):
			p.gold = 0
			break
	p.faith += faith
	_research(p, science)
	_advance_civics(p, culture)
	Tourism.update(self, pid, culture)
	GreatPeople.update(self, pid)
	_check_victory()


func _grow_city(c: City, rep: Dictionary, effects: Array[Dictionary]) -> void:
	var surplus: int = int(rep["food_surplus"])
	var box: int = int(rep["growth_box"])
	var cap: int = int(rep["housing"])
	if c.support < data.rule_int("support.unrest_below", 30):
		cap = mini(cap, c.size)
	c.food += surplus
	if c.food >= box:
		if c.size < cap:
			c.size += 1
			c.food = 0
			_after_size_change(c)
			message(c.owner, "msg_city_grew", [c.name, c.size])
			event.emit("city_grew", {"city": c.id, "size": c.size})
		else:
			c.food = box
	elif c.food < 0:
		c.food = 0
		if c.size > 1 and bool(data.rule("city.shrink_on_starvation", true)):
			c.size -= 1
			_after_size_change(c)
		else:
			# Disband a settler supported by the city if any.
			for u: Unit in units_supported_by(c):
				if has_ability(u, "found_city"):
					remove_unit(u.id)
					break
		message(c.owner, "msg_city_starved", [c.name])
		event.emit("city_starved", {"city": c.id})


func _after_size_change(c: City) -> void:
	if c.auto_assign or not player(c.owner).human:
		Economy.auto_assign(self, c)
		return
	# Manual cities: keep assignments, fix the citizen count.
	while c.worked.size() + c.specialist_count() > c.size:
		if c.specialist_count() > 0:
			for k: String in c.specialists.keys():
				c.specialists[k] = int(c.specialists[k]) - 1
				if int(c.specialists[k]) <= 0:
					c.specialists.erase(k)
				break
		else:
			c.worked.pop_back()
	while c.idle_citizens() > 0:
		_work_best_free_tile(c)


func _produce(c: City, rep: Dictionary, effects: Array[Dictionary]) -> void:
	var surplus: int = int(rep["shield_surplus"])
	if c.production.is_empty():
		if surplus > 0:
			c.shields += surplus
		elif surplus < 0:
			_starve_units(c)
		return
	var kind: String = c.production["kind"]
	var id: String = c.production["id"]
	if surplus < 0:
		_starve_units(c)
		surplus = 0
	c.shields += Economy.production_gain(surplus, kind, effects, kind == "building" and bool(data.find("buildings", id).get("wonder", false)))
	var cost: int = Economy.cost_of(self, kind, id)
	if c.shields < cost:
		return
	if not _production_still_valid(c):
		c.production = {}
		return
	match kind:
		"unit":
			var ud: Dictionary = data.find("units", id)
			var pop_cost: int = GameData.int_of(ud, "pop_cost")
			if pop_cost > 0 and c.size <= pop_cost:
				return
			c.size -= pop_cost
			var u: Unit = create_unit(id, c.owner, unit_spawn_cell(c, id), c.id)
			u.veteran = Modifiers.total(effects, "veteran_units") > 0
			# Geologists go surveying on their own (the AI drives its own units).
			if player(c.owner).human and bool((ud.get("survey", {}) as Dictionary).get("auto", false)) and Automation.can_auto_survey(self, u):
				u.activity = Automation.SURVEY
			player(c.owner).units_built += 1
			if pop_cost > 0:
				_after_size_change(c)
		"building":
			var bd: Dictionary = data.find("buildings", id)
			if bool(bd.get("project", false)):
				if not projects_done.has(id):
					projects_done[id] = c.owner
				player(c.owner).projects[id] = turn
				record(c.owner, "hist_project", [civ_key(c.owner), "buildings:" + id])
				_on_built(c, bd)
				if bd.get("victory", "") == "science":
					_win(c.owner, "science")
				c.production = {}
				c.shields -= cost
				message(c.owner, "msg_built", [c.name, "buildings:" + id])
				event.emit("built", {"city": c.id, "kind": kind, "id": id, "owner": c.owner, "wonder": true})
				return
			c.buildings.append(id)
			_on_built(c, bd)
			if bd.has("tile") and c.production.has("cell"):
				var wcell: Vector2i = c.production["cell"]
				c.districts[wcell] = "wonder"
				c.wonder_tiles[wcell] = id
				_district_cells[wcell] = c.id
				c.worked.erase(wcell)
				for other3: City in cities.values():
					other3.worked.erase(wcell)
				map.set_improvement(wcell, "land", "")
				map.touch(wcell)
			if bool(bd.get("wonder", false)):
				wonders[id] = c.id
				record(c.owner, "hist_wonder", [civ_key(c.owner), "buildings:" + id, c.name])
				for other: City in cities.values():
					if other != c and other.production.get("id", "") == id:
						other.production = {}
			c.production = {}
			_after_size_change(c)
		"district":
			var cell: Vector2i = c.production.get("cell", Vector2i(-1, -1))
			c.districts[cell] = id
			_district_cells[cell] = c.id
			c.worked.erase(cell)
			for other2: City in cities.values():
				other2.worked.erase(cell)
			map.set_improvement(cell, "land", "")
			c.production = {}
			_after_size_change(c)
	c.shields -= cost
	_next_from_queue(c)
	message(c.owner, "msg_built", [c.name, "%s:%s" % [{"unit": "units", "building": "buildings", "district": "districts"}[kind], id]])
	event.emit("built", {"city": c.id, "kind": kind, "id": id, "owner": c.owner,
		"wonder": bool(data.find("buildings", id).get("wonder", false)) if kind == "building" else false})


## Adds an item to the end of a city's queue.
func enqueue(cid: int, kind: String, id: String, cell: Vector2i = Vector2i(-1, -1)) -> bool:
	var c: City = city(cid)
	if c == null or not can_produce(c, kind, id):
		return false
	if c.production.is_empty():
		return set_production(cid, kind, id, cell)
	var item: Dictionary = {"kind": kind, "id": id}
	if cell.x >= 0:
		item["cell"] = cell
	c.queue.append(item)
	changed.emit()
	return true


## After an item is done, the city moves on to the next one it can still make.
func _next_from_queue(c: City) -> void:
	while not c.queue.is_empty():
		var q: Dictionary = c.queue.pop_front()
		var before: Dictionary = c.production
		c.production = {}
		if set_production(c.id, str(q["kind"]), str(q["id"]), q.get("cell", Vector2i(-1, -1))):
			return
		c.production = before


func _production_still_valid(c: City) -> bool:
	var kind: String = c.production["kind"]
	var id: String = c.production["id"]
	if kind == "building" and needs_tile(kind, id):
		var wc: Vector2i = c.production.get("cell", Vector2i(-1, -1))
		return can_produce(c, kind, id) and district_id_at(wc).is_empty() and tile_city_id(wc) == c.id
	if kind != "district":
		return can_produce(c, kind, id)
	var cell: Vector2i = c.production.get("cell", Vector2i(-1, -1))
	return not c.has_district(id) and district_id_at(cell).is_empty() and tile_city_id(cell) == c.id


func _starve_units(c: City) -> void:
	for u: Unit in units_supported_by(c):
		if is_military(u):
			remove_unit(u.id)
			return


func _city_culture(c: City, amount: int) -> void:
	c.culture += maxi(0, amount)
	var thresholds: Array = data.rule("city.border_thresholds", [0])
	var max_r: int = data.rule_int("city.max_border_radius", 4)
	var radius := 1
	for i: int in thresholds.size():
		if c.culture >= int(thresholds[i]):
			radius = i + 1
	radius = mini(radius, max_r)
	if radius > c.border_radius:
		c.border_radius = radius
		_claim_tiles(c)
		message(c.owner, "msg_borders", [c.name])
		event.emit("borders", {"city": c.id})
		if c.auto_assign or not player(c.owner).human:
			Economy.auto_assign(self, c)


## Tears down a building of a city to save its upkeep (see Megaprojects).
func demolish_building(cid: int, building_id: String) -> bool:
	var c: City = city(cid)
	if c == null or not Megaprojects.demolish(self, c, building_id):
		return false
	changed.emit()
	return true


func _sell_building(p: Player) -> bool:
	for c: City in cities_of(p.id):
		for b: String in c.buildings:
			var bd: Dictionary = data.find("buildings", b)
			if bool(bd.get("wonder", false)) or bool(bd.get("capital", false)) or GameData.int_of(bd, "upkeep") == 0:
				continue
			c.buildings.erase(b)
			p.gold += GameData.int_of(bd, "cost")
			message(p.id, "msg_sold", ["buildings:" + b])
			return true
	return false


func _research(p: Player, science: int) -> void:
	if p.research.is_empty() or p.knows(p.research):
		var opts: Array[String] = available_techs(p.id)
		if opts.is_empty():
			return
		if not p.human:
			p.research = opts[0]
		else:
			p.research_progress += science
			return
	p.research_progress += science
	var cost: int = tech_cost(p.research, p.id)
	while not p.research.is_empty() and p.research_progress >= cost:
		p.research_progress -= cost
		var done: String = p.research
		p.techs[done] = true
		p.research = ""
		message(p.id, "msg_tech", ["techs:" + done])
		event.emit("tech", {"player": p.id, "tech": done})
		update_era(p)
		_clamp_rates(p)
		if p.human:
			_next_toward_goal(p)
			if not p.research.is_empty():
				cost = tech_cost(p.research, p.id)
		if not p.human:
			var opts2: Array[String] = available_techs(p.id)
			if not opts2.is_empty():
				p.research = opts2[0]
				cost = tech_cost(p.research, p.id)


func _advance_civics(p: Player, culture: int) -> void:
	p.civic_progress += culture
	if p.civic.is_empty() or p.civics.has(p.civic):
		if not p.human:
			var opts: Array[String] = available_civics(p.id)
			if not opts.is_empty():
				p.civic = opts[0]
		if p.civic.is_empty():
			return
	var cost: int = civic_cost(p.civic)
	if p.civic_progress >= cost:
		p.civic_progress -= cost
		var done: String = p.civic
		p.civics[done] = true
		p.civic = ""
		p.policy_free = true
		message(p.id, "msg_civic", ["civics:" + done])
		event.emit("civic", {"player": p.id, "civic": done})


func _end_round() -> void:
	_spread_religions()
	var reports: Dictionary = {}
	for d: Array in Support.update_all(self, reports):
		_defect(d[0] as City, int(d[1]))
	for f: Array in TileLoyalty.update_all(self, reports):
		_flip_tile(f[0] as Vector2i, int(f[1]))
	Revolts.update_all(self)
	Revolts.move_bandits(self)
	LivingMap.update_all(self)
	Trade.update_routes(self)
	Pipelines.update(self)
	Diplomacy.update(self)
	Congress.update(self)
	ClimateChange.update(self)
	if turn % 10 == 0:
		for sp: Player in players:
			if not sp.barbarian:
				var arr: Array = score_history.get(str(sp.id), [])
				arr.append(score(sp.id) if sp.alive else 0)
				score_history[str(sp.id)] = arr
	Victory.check(self)
	if game_over:
		return
	for fc: Vector2i in fallout.keys():
		fallout[fc] = int(fallout[fc]) - 1
		if int(fallout[fc]) <= 0:
			fallout.erase(fc)
			map.touch(fc)
	turn += 1
	if turn > max_turns():
		var best := -1
		var best_score := -1
		for p: Player in alive_players():
			var s: int = score(p.id)
			if s > best_score:
				best_score = s
				best = p.id
		_win(best, "score")


# ---------------------------------------------------------------- victory

func score(pid: int) -> int:
	var p: Player = player(pid)
	var s := 0
	for c: City in cities_of(pid):
		s += c.size * data.rule_int("score.per_citizen", 1)
		s += c.culture / maxi(1, data.rule_int("score.culture_divisor", 50))
	s += p.techs.size() * data.rule_int("score.per_tech", 2)
	s += p.civics.size() * data.rule_int("score.per_civic", 1)
	for b: String in wonders:
		if city(int(wonders[b])) != null and city(int(wonders[b])).owner == pid:
			s += data.rule_int("score.per_wonder", 5)
	return s


func _check_elimination(pid: int) -> void:
	var p: Player = player(pid)
	if p == null or not p.alive:
		return
	if not cities_of(pid).is_empty():
		return
	for u: Unit in units_of(pid):
		if has_ability(u, "found_city"):
			return
	if turn <= 1 and not units_of(pid).is_empty():
		return
	p.alive = false
	for u2: Unit in units_of(pid):
		remove_unit(u2.id)
	for other: Player in players:
		other.at_war.erase(pid)
	message(-1, "msg_eliminated", [civ_key(pid)])
	event.emit("eliminated", {"player": pid})
	_check_victory()


func _check_victory() -> void:
	if game_over:
		return
	var alive: Array[Player] = alive_players()
	if alive.size() == 1 and players.size() > 1:
		_win(alive[0].id, "conquest")
		return
	var humans_alive := false
	var had_human := false
	for p: Player in players:
		if p.human:
			had_human = true
			if p.alive:
				humans_alive = true
	if had_human and not humans_alive:
		var best := -1
		var best_score := -1
		for p2: Player in alive:
			if score(p2.id) > best_score:
				best_score = score(p2.id)
				best = p2.id
		_win(best, "conquest")


func _win(pid: int, kind: String) -> void:
	if game_over:
		return
	record(pid, "hist_victory", [civ_key(pid), "str:victory_" + kind])
	game_over = true
	winner = pid
	victory = kind
	event.emit("game_over", {"winner": pid, "victory": kind})
	changed.emit()


# ---------------------------------------------------------------- save / load

func to_dict() -> Dictionary:
	var us: Array = []
	for uid: int in units:
		us.append((units[uid] as Unit).to_dict())
	var cs: Array = []
	for cid: int in cities:
		cs.append((cities[cid] as City).to_dict())
	var ps: Array = []
	for p: Player in players:
		ps.append(p.to_dict())
	var offers: Dictionary = {}
	for k: int in peace_offers:
		offers[str(k)] = peace_offers[k]
	return {
		"format": 1, "turn": turn, "current": current, "next_id": next_id,
		"seed": game_seed, "rng_state": str(rng.state),
		"map": map.to_dict(), "players": ps, "units": us, "cities": cs,
		"tile_owner": Array(tile_owner), "tile_city": Array(tile_city), "tile_loyalty": _loyalty_list(),
		"bandits": _bandit_list(),
		"wonders": wonders.duplicate(), "religions": religions.duplicate(true),
		"living": _living_dict(), "wonder_finders": wonder_finders.duplicate(), "great_people_born": great_people_born.duplicate(),
		"projects_done": projects_done.duplicate(), "fallout": _cell_values(fallout), "congress": congress.duplicate(true),
		"sea_level": sea_level, "history": history.duplicate(true), "score_history": score_history.duplicate(true),
		"trade_routes": trade_routes.duplicate(true), "pipelines": Pipelines.to_dict(self), "plant_owner": PowerGrid.to_list(self), "watch": WatchPosts.to_dict(self),
		"treaties": treaties.duplicate(true), "memory": memory.duplicate(true), "deal_offers": deal_offers.duplicate(true), "deal_mutes": deal_mutes.duplicate(),
		"peace_offers": offers, "game_over": game_over, "winner": winner, "victory": victory,
		"messages": messages.duplicate(true), "settings": settings.duplicate(),
	}


func _living_dict() -> Dictionary:
	var timer_list: Array = []
	for c: Vector2i in timers:
		var t: Array = timers[c]
		timer_list.append([c.x, c.y, int(t[0]), str(t[1]), str(t[2])])
	return {
		"version": living_version, "emissions": emissions, "timers": timer_list,
		"pressure": _cell_values(pressure), "water_until": _cell_values(water_until),
		"cleared": _cell_values(cleared), "ash": _cell_values(ash), "rumble": _cell_values(rumble),
	}


static func _cell_values(d: Dictionary) -> Array:
	var out: Array = []
	for c: Vector2i in d:
		var v: Variant = d[c]
		out.append([c.x, c.y, snappedf(float(v), 0.01) if typeof(v) == TYPE_FLOAT else (1 if typeof(v) == TYPE_BOOL else v)])
	return out


func _load_living(d: Dictionary) -> void:
	living_version = int(d.get("version", 0))
	emissions = float(d.get("emissions", 0.0))
	for e: Array in d.get("timers", []):
		timers[Vector2i(int(e[0]), int(e[1]))] = [int(e[2]), str(e[3]), str(e[4])]
	for e2: Array in d.get("pressure", []):
		pressure[Vector2i(int(e2[0]), int(e2[1]))] = float(e2[2])
	for e3: Array in d.get("water_until", []):
		water_until[Vector2i(int(e3[0]), int(e3[1]))] = int(e3[2])
	for e4: Array in d.get("cleared", []):
		cleared[Vector2i(int(e4[0]), int(e4[1]))] = true
	for e5: Array in d.get("ash", []):
		ash[Vector2i(int(e5[0]), int(e5[1]))] = int(e5[2])
	for e6: Array in d.get("rumble", []):
		rumble[Vector2i(int(e6[0]), int(e6[1]))] = int(e6[2])


func _bandit_list() -> Array:
	var out: Array = []
	for uid: int in bandit_since:
		out.append([uid, int(bandit_since[uid])])
	return out


func _loyalty_list() -> Array:
	var out: Array = []
	for c: Vector2i in tile_loyalty:
		out.append([c.x, c.y, int(tile_loyalty[c]), int(tile_pull.get(c, -1))])
	return out


static func from_dict(data_: GameData, d: Dictionary) -> World:
	var w := World.new()
	w.data = data_
	w.map = HexMap.new()
	if w.map.load_dict(d["map"]) != OK:
		return null
	w._init_terrain()
	w.turn = int(d["turn"])
	w.current = int(d["current"])
	w.next_id = int(d["next_id"])
	w.game_seed = int(d.get("seed", 0))
	w.rng.seed = w.game_seed
	w.rng.state = int(str(d.get("rng_state", "0")))
	for pd: Dictionary in d["players"]:
		w.players.append(Player.from_dict(pd))
	for ud: Dictionary in d["units"]:
		var u: Unit = Unit.from_dict(ud)
		w.units[u.id] = u
		w._index_unit(u)
	for cd: Dictionary in d["cities"]:
		var c: City = City.from_dict(cd)
		w.cities[c.id] = c
		w._city_cells[c.cell] = c.id
		for dc: Vector2i in c.districts:
			w._district_cells[dc] = c.id
	w.tile_owner = PackedInt32Array(d["tile_owner"] as Array)
	w.tile_city = PackedInt32Array(d["tile_city"] as Array)
	for bd: Array in d.get("bandits", []):
		w.bandit_since[int(bd[0])] = int(bd[1])
	for e: Array in d.get("tile_loyalty", []):
		var lc := Vector2i(int(e[0]), int(e[1]))
		w.tile_loyalty[lc] = int(e[2])
		w.tile_pull[lc] = int(e[3])
	for k: String in (d.get("wonders", {}) as Dictionary):
		w.wonders[k] = int(d["wonders"][k])
	w.religions = (d.get("religions", {}) as Dictionary).duplicate(true)
	for rid: String in w.religions:
		w.religions[rid]["founder"] = int(w.religions[rid]["founder"])
		w.religions[rid]["holy_city"] = int(w.religions[rid]["holy_city"])
	for k2: String in (d.get("peace_offers", {}) as Dictionary):
		w.peace_offers[int(k2)] = int(d["peace_offers"][k2])
	w.game_over = bool(d.get("game_over", false))
	w.winner = int(d.get("winner", -1))
	w.victory = str(d.get("victory", ""))
	for m: Dictionary in d.get("messages", []):
		w.messages.append(m)
	var st: Dictionary = (d.get("settings", {}) as Dictionary)
	for k: String in st:
		w.settings[k] = st[k]
	for p: Player in w.players:
		if p.era.is_empty():
			p.era = w.era_of_player(p)
	w._load_living(d.get("living", {}))
	for t: Dictionary in d.get("treaties", []):
		var td: Dictionary = t.duplicate()
		td["a"] = int(td["a"])
		td["b"] = int(td["b"])
		td["until"] = int(td.get("until", -1))
		w.treaties.append(td)
	w.memory = (d.get("memory", {}) as Dictionary).duplicate(true)
	for k4: String in w.memory:
		for m4: Dictionary in w.memory[k4]:
			m4["value"] = int(m4["value"])
			m4["until"] = int(m4["until"])
	for mk: String in (d.get("deal_mutes", {}) as Dictionary):
		w.deal_mutes[mk] = int(d["deal_mutes"][mk])
	for o: Dictionary in d.get("deal_offers", []):
		w.deal_offers.append({"from": int(o["from"]), "to": int(o["to"]), "give": _int_items(o["give"]), "get": _int_items(o["get"])})
	for tr: Dictionary in d.get("trade_routes", []):
		w.trade_routes.append({"from": int(tr["from"]), "to": int(tr["to"]), "owner": int(tr["owner"]),
			"sea": bool(tr.get("sea", false)), "since": int(tr.get("since", 0))})
	Pipelines.load_dict(w, d.get("pipelines", {}))
	PowerGrid.load_list(w, d.get("plant_owner", []))
	WatchPosts.load_dict(w, d.get("watch", {}))
	for k6: String in (d.get("projects_done", {}) as Dictionary):
		w.projects_done[k6] = int(d["projects_done"][k6])
	for e7: Array in d.get("fallout", []):
		w.fallout[Vector2i(int(e7[0]), int(e7[1]))] = int(e7[2])
	w.congress = (d.get("congress", {}) as Dictionary).duplicate(true)
	w.sea_level = int(d.get("sea_level", 0))
	for hd: Dictionary in d.get("history", []):
		w.history.append(hd)
	w.score_history = (d.get("score_history", {}) as Dictionary).duplicate(true)
	for k5: String in (d.get("great_people_born", {}) as Dictionary):
		w.great_people_born[k5] = int(d["great_people_born"][k5])
	for k3: String in (d.get("wonder_finders", {}) as Dictionary):
		w.wonder_finders[k3] = int(d["wonder_finders"][k3])
	LivingMap.ensure(w)
	return w


func save_to_file(path: String) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(to_dict()))
	return OK


static func load_from_file(data_: GameData, path: String) -> World:
	if not FileAccess.file_exists(path):
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		return null
	return from_dict(data_, parsed as Dictionary)
