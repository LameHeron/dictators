class_name AIPlayer
extends RefCounted
## Heuristic computer player. World calls play_turn() for every AI player.
## Simple on purpose: expand, build, defend, research, and attack weaker
## neighbors. All tunables come from rules.ai in YAML.

const SITE_SEARCH_RADIUS: int = 10
const ATTACK_SEARCH_RADIUS: int = 12
const MIN_ATTACK_CHANCE: float = 0.45

## Building priorities, cheapest-first within the list.
const BUILD_ORDER: Array[String] = [
	"monument", "granary", "temple", "library", "marketplace", "city_walls", "aqueduct",
	"shrine", "workshop", "amphitheater", "barracks", "castle", "monastery", "arsenal", "university", "printing_house", "observatory", "museum", "bank", "cathedral", "factory", "lighthouse",
	"watermill", "windmill", "oil_power_plant", "gas_power_plant", "railway_station", "hospital", "sewer_system", "stadium", "park", "apartment_block", "cinema", "stock_exchange", "military_academy", "research_lab", "shopping_mall", "coal_power_plant", "steel_mill", "nuclear_plant", "solar_farm",
	"fusion_plant", "carbon_capture", "arcology",
]
const DISTRICT_ORDER: Array[String] = ["campus", "spaceport", "hydro_station", "commercial", "holy_site", "industrial", "residential", "theater", "harbor", "encampment"]


func play_turn(world: World, p: Player) -> void:
	_choose_goal(world, p)
	_choose_research(world, p)
	_choose_government(world, p)
	_manage_religion(world, p)
	Religion.ai_turn(world, p.id)
	Policies.ai_fill(world, p.id)
	StatePolicy.ai_update(world, p.id)
	_diplomacy(world, p)
	Diplomacy.ai_turn(world, p.id)
	Pipelines.ai_turn(world, p.id)
	_manage_rates(world, p)
	for c: City in world.cities_of(p.id):
		_manage_city(world, p, c)
	_spend_gold(world, p)
	var ids: Array = []
	for u: Unit in world.units_of(p.id):
		ids.append(u.id)
	for uid: int in ids:
		var u2: Unit = world.unit(uid)
		if u2 != null and not world.game_over:
			_move_unit(world, p, u2)


# ---------------------------------------------------------------- empire

## Picks the victory to aim for from the industrial era on, and looks again every 40 turns.
func _choose_goal(world: World, p: Player) -> void:
	if world.era_index(p.era) < world.era_index("industrial"):
		return
	if not p.ai_goal.is_empty() and world.turn % 40 != p.id:
		return
	var pr: Dictionary = Victory.progress(world, p.id)
	var scores: Dictionary = {
		"science": 0.4 + float(pr.get("science", 0.0)) + _tech_rank(world, p) * 0.5,
		"culture": 0.2 + float(pr.get("culture", 0.0)) * 1.2,
		"religion": (0.1 + float(pr.get("religion", 0.0))) if not p.religion.is_empty() else 0.0,
		"diplomacy": 0.2 + float(pr.get("diplomacy", 0.0)) + float(Diplomacy.allies_of(world, p.id).size()) * 0.1,
		"conquest": _strength_rank(world, p) * 0.6,
	}
	var best := "science"
	var best_v := -1.0
	for g: String in scores:
		var v: float = float(scores[g]) + world.rng.randf() * 0.15
		if v > best_v:
			best_v = v
			best = g
	p.ai_goal = best


## 1 when the player leads in techs, 0 when last.
func _tech_rank(world: World, p: Player) -> float:
	var better := 0
	var n := 0
	for o: Player in world.alive_players():
		if o.id != p.id and not o.barbarian:
			n += 1
			if o.techs.size() > p.techs.size():
				better += 1
	return 1.0 - float(better) / float(maxi(1, n))


func _strength_rank(world: World, p: Player) -> float:
	var mine: int = world.military_strength(p.id)
	var weakest := 1 << 30
	for o: Player in world.alive_players():
		if o.id != p.id and not o.barbarian and p.met.has(o.id):
			weakest = mini(weakest, world.military_strength(o.id))
	if weakest == 1 << 30:
		return 0.0
	return clampf(float(mine) / float(maxi(1, weakest)) / 3.0, 0.0, 1.0)


func _choose_research(world: World, p: Player) -> void:
	if p.ai_goal == "science" and (p.research.is_empty() or p.knows(p.research)):
		for t: String in world.tech_path(p.id, "mars_colonization"):
			if world.can_research(p.id, t):
				p.research = t
				break
	if p.research.is_empty() or p.knows(p.research):
		var opts: Array[String] = world.available_techs(p.id)
		if not opts.is_empty():
			opts.sort_custom(func(a: String, b: String) -> bool: return world.tech_cost(a, p.id) < world.tech_cost(b, p.id))
			p.research = opts[world.rng.randi_range(0, mini(2, opts.size() - 1))]
	if p.civic.is_empty() or p.civics.has(p.civic):
		var copts: Array[String] = world.available_civics(p.id)
		if not copts.is_empty():
			p.civic = copts[world.rng.randi_range(0, copts.size() - 1)]


func _choose_government(world: World, p: Player) -> void:
	if p.anarchy_turns > 0:
		return
	var govs: Array[String] = world.available_governments(p.id)
	var best: String = p.government
	var best_i: int = world.data.index_of("governments", p.government)
	for g: String in govs:
		var i: int = world.data.index_of("governments", g)
		# Avoid governments with war weariness while at war.
		if world.in_war(p.id) and Modifiers.total(_effects_of(world, g), "war_unhappiness") > 0:
			continue
		if i > best_i:
			best_i = i
			best = g
	if best != p.government:
		world.change_government(p.id, best)


func _effects_of(world: World, gov: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in world.data.find("governments", gov).get("effects", []):
		out.append(e)
	return out


func _manage_religion(world: World, p: Player) -> void:
	if not world.can_found_religion(p.id):
		return
	var founders: Array[String] = world.free_beliefs("founder")
	var followers: Array[String] = world.free_beliefs("follower")
	if founders.is_empty() or followers.is_empty():
		return
	world.found_religion(p.id, founders[world.rng.randi_range(0, founders.size() - 1)], followers[world.rng.randi_range(0, followers.size() - 1)])


func _diplomacy(world: World, p: Player) -> void:
	var mine: int = world.military_strength(p.id)
	for other: int in p.met:
		var op: Player = world.player(other)
		if op == null or not op.alive:
			continue
		var theirs: int = world.military_strength(other)
		if p.is_at_war(other):
			var war_turns: int = world.turn - int(p.at_war[other])
			if (mine < theirs and war_turns > 5) or war_turns > world.data.rule_int("ai.peace_after_turns", 15):
				world.propose_peace(p.id, other)
		else:
			var since: int = world.turn - int(p.peace_since.get(other, -100))
			var att: int = Diplomacy.attitude_value(world, p.id, other)
			var pct: int = world.data.rule_int("ai.war_chance_pct", 3) + maxi(0, -att) / 10 + (12 if p.ai_goal == "conquest" else 0)
			if since > 10 and att < 20 and mine > theirs * 3 / 2 and world.rng.randi_range(1, 100) <= pct:
				world.declare_war(p.id, other)


func _manage_rates(world: World, p: Player) -> void:
	var mx: int = world.max_rate(p.id)
	if mx <= 0:
		return
	var disorder := false
	var alarm: int = world.data.rule_int("ai.support_alarm", 40)
	for c: City in world.cities_of(p.id):
		if c.disorder or c.support < alarm:
			disorder = true
	var lux: int = mini(p.luxury_rate + 10, 40) if disorder else maxi(0, p.luxury_rate - 10)
	var sci: int = mini(mx, 100 - lux)
	if p.gold < 20:
		sci = mini(sci, 40)
	if 100 - sci - lux > mx:
		sci = 100 - lux - mx
	world.set_rates(p.id, sci, lux)


# ---------------------------------------------------------------- cities

func _manage_city(world: World, p: Player, c: City) -> void:
	var shaky: bool = c.support < world.data.rule_int("ai.support_alarm", 40)
	var calming: bool = not c.production.is_empty() and c.production.get("id", "") == _support_building(world, c)
	if not c.production.is_empty() and c.production["kind"] != "unit" and not (shaky and not calming):
		return
	var choice: Dictionary = _pick_production(world, p, c)
	if choice.is_empty():
		return
	if c.production.get("kind", "") == choice["kind"] and c.production.get("id", "") == choice["id"]:
		return
	if choice.has("cell"):
		world.set_production(c.id, choice["kind"], choice["id"], choice["cell"])
	else:
		world.set_production(c.id, choice["kind"], choice["id"])


func _pick_production(world: World, p: Player, c: City) -> Dictionary:
	var defenders: int = _defenders_in(world, c)
	var wanted: int = world.data.rule_int("ai.defenders_per_city", 2)
	var shaky: bool = c.support < world.data.rule_int("ai.support_alarm", 40)
	if shaky:
		wanted += 1   # a garrison steadies a wavering city
	if defenders < wanted:
		var d: String = _best_unit(world, c, "defense")
		if not d.is_empty():
			return {"kind": "unit", "id": d}
	if shaky:
		var calm: String = _support_building(world, c)
		if not calm.is_empty():
			return {"kind": "building", "id": calm}
	var settlers: int = _count_ability(world, p, "found_city")
	var max_settlers: int = world.data.rule_int("ai.max_settlers", 2)
	if c.size >= 2 and settlers < max_settlers and world.cities_of(p.id).size() < 14 and _has_room(world, c):
		var s: String = _unit_with_ability(world, c, "found_city")
		if not s.is_empty():
			return {"kind": "unit", "id": s}
	var workers: int = _count_ability(world, p, "build_improvements") - settlers
	if workers < (world.cities_of(p.id).size() + 1) / 2:
		var w: String = _unit_with_ability(world, c, "build_improvements", "found_city")
		if not w.is_empty():
			return {"kind": "unit", "id": w}
	var geologists := 0
	for gu: Unit in world.units_of(p.id):
		if not world.unit_def(gu).get("survey", {}).is_empty() and not world.has_ability(gu, "build_improvements"):
			geologists += 1
	if geologists == 0 and world.cities_of(p.id).size() >= 2:
		for ud0: Dictionary in world.data.all("units"):
			if not (ud0.get("survey", {}) as Dictionary).is_empty() and not (ud0.get("abilities", []) as Array).has("build_improvements") and world.can_produce(c, "unit", ud0["id"]):
				return {"kind": "unit", "id": ud0["id"]}
	if not world.in_war(p.id) and c.size >= 3 and _count_ability(world, p, "trade_route") == 0 and Trade.routes_of(world, p.id).size() < Trade.capacity(world, p.id):
		var tu: String = _unit_with_ability(world, c, "trade_route")
		if not tu.is_empty():
			return {"kind": "unit", "id": tu}
	# Wafers and chips: one plant of each manufactured resource the player lacks,
	# the biggest city readying its industrial zone and factory first.
	var maker: String = Industry.ai_producer(world, c)
	if not maker.is_empty():
		return {"kind": "building", "id": maker}
	var plant: String = Industry.ai_wanted(world, p.id)
	if not plant.is_empty() and c == _biggest_city(world, p):
		var pre: Array = Industry.ai_prerequisite(world, c, plant)
		if pre.size() == 2 and str(pre[0]) == "district" and not _district_in_progress(c, str(pre[1])):
			var dcell: Vector2i = _best_district_site(world, c, str(pre[1]))
			if dcell.x >= 0:
				return {"kind": "district", "id": pre[1], "cell": dcell}
		elif pre.size() == 2 and str(pre[0]) == "building":
			return {"kind": "building", "id": pre[1]}
	if world.in_war(p.id) and _military_count(world, p) < world.cities_of(p.id).size() * 3:
		if _air_count(world, p) < world.cities_of(p.id).size() and world.rng.randi_range(1, 100) <= 35:
			var air: String = _best_air(world, c)
			if not air.is_empty():
				return {"kind": "unit", "id": air}
		var a: String = _best_unit(world, c, "attack")
		if not a.is_empty():
			return {"kind": "unit", "id": a}
	var goal_pick: Dictionary = _goal_production(world, p, c)
	if not goal_pick.is_empty():
		return goal_pick
	# An air force of about one plane per two cities once flight is known.
	if _air_count(world, p) < (world.cities_of(p.id).size() + 1) / 2 and world.rng.randi_range(1, 100) <= (40 if world.in_war(p.id) else 10):
		var air3: String = _best_air(world, c)
		if not air3.is_empty():
			return {"kind": "unit", "id": air3}
	for b: Dictionary in world.data.all("buildings"):
		if bool(b.get("project", false)) and world.can_produce(c, "building", b["id"]):
			return {"kind": "building", "id": b["id"]}
	if world.rng.randi_range(1, 100) <= (50 if p.ai_goal == "culture" else 15):
		for wb: Dictionary in world.data.all("buildings"):
			if bool(wb.get("wonder", false)) and world.can_produce(c, "building", wb["id"]):
				if world.needs_tile("building", wb["id"]):
					var site: Vector2i = _best_wonder_site(world, c, wb["id"])
					if site.x >= 0:
						return {"kind": "building", "id": wb["id"], "cell": site}
					continue
				return {"kind": "building", "id": wb["id"]}
	# A dictator's pride: a megaproject now and then, while the treasury is full.
	if world.rng.randi_range(1, 100) <= (25 if p.ai_goal == "culture" else 8):
		var mega: String = Megaprojects.ai_pick(world, c)
		if not mega.is_empty():
			return {"kind": "building", "id": mega}
	var district: Dictionary = _pick_district(world, c)
	var wants_district: bool = c.districts.size() < 1 + c.size / 3
	if wants_district and not district.is_empty():
		return district
	for bid: String in BUILD_ORDER:
		if world.can_produce(c, "building", bid):
			return {"kind": "building", "id": bid}
	var terminal: String = Pipelines.ai_terminal(world, c)
	if not terminal.is_empty():
		return {"kind": "building", "id": terminal}
	if not district.is_empty():
		return district
	if _military_count(world, p) < world.cities_of(p.id).size() * 2:
		if _air_count(world, p) < world.cities_of(p.id).size() / 2:
			var air2: String = _best_air(world, c)
			if not air2.is_empty():
				return {"kind": "unit", "id": air2}
		var any: String = _best_unit(world, c, "attack")
		if not any.is_empty():
			return {"kind": "unit", "id": any}
	# Nothing useful: let shields accumulate for the next unlocked item.
	world.set_production(c.id, "", "")
	return {}


## The cheapest building this city can make that raises state support.
func _support_building(world: World, c: City) -> String:
	var best := ""
	var best_cost := 1 << 30
	for b: Dictionary in world.data.all("buildings"):
		if bool(b.get("wonder", false)) or Megaprojects.is_megaproject(b) or not world.can_produce(c, "building", b["id"]):
			continue
		var helps := false
		for e: Dictionary in b.get("effects", []):
			if str(e.get("kind", "")) == "support" or str(e.get("kind", "")) == "content":
				helps = true
		var cost: int = Economy.cost_of(world, "building", b["id"])
		if helps and cost < best_cost:
			best = b["id"]
			best_cost = cost
	return best


func _pick_district(world: World, c: City) -> Dictionary:
	for did: String in DISTRICT_ORDER:
		if world.can_produce(c, "district", did):
			var cell: Vector2i = _best_district_site(world, c, did)
			if cell.x >= 0:
				return {"kind": "district", "id": did, "cell": cell}
	return {}


## Buys the cheapest-to-finish non-unit production when the treasury is large,
## and spends faith on buildings once founding a religion is no longer the goal.
func _spend_gold(world: World, p: Player) -> void:
	var keep_faith: int = 0 if not p.religion.is_empty() or world.free_beliefs("founder").is_empty() else world.data.rule_int("religion.found_cost", 40)
	for c0: City in world.cities_of(p.id):
		var fp: int = world.faith_price(c0.id)
		if fp > 0 and p.faith - fp >= keep_faith:
			world.buy_with_faith(c0.id)
	var reserve: int = 60 + world.cities_of(p.id).size() * 10
	# Upgrade old units standing at home, military first.
	for u: Unit in world.units_of(p.id):
		if world.is_military(u) and world.can_upgrade(u) and p.gold - world.upgrade_cost(u) >= reserve:
			world.upgrade_unit(u.id)
	var guard := 0
	while p.gold > reserve and guard < 4:
		guard += 1
		var best: City = null
		var best_cost := 1 << 30
		for c: City in world.cities_of(p.id):
			if c.production.is_empty():
				continue
			var price: int = Economy.buy_cost(world, c)
			if price > 0 and price < best_cost and p.gold - price >= reserve:
				best_cost = price
				best = c
		if best == null or not world.buy_production(best.id):
			return


## The wonder site that costs the city the least: the poorest tile.
func _best_wonder_site(world: World, c: City, wid: String) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_score := 1 << 20
	for cell: Vector2i in world.wonder_sites(c, wid):
		var y: Dictionary = Economy.tile_yields(world, cell, world.player(c.owner), [])
		var score: int = int(y.get("food", 0)) * 3 + int(y.get("shields", 0)) * 2 + int(y.get("trade", 0))
		if score < best_score:
			best_score = score
			best = cell
	return best


func _best_district_site(world: World, c: City, did: String) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_score := -1000
	for cell: Vector2i in world.district_sites(c, did):
		var dy: Dictionary = Economy.district_yields(world, c, cell, did)
		var score := 0
		for y: String in (dy["yields"] as Dictionary):
			score += int(dy["yields"][y]) * 3
		var base: Dictionary = Economy.tile_yields(world, cell, world.player(c.owner), [])
		score -= int(base["food"]) + int(base["shields"]) + int(base["trade"])
		if score > best_score:
			best_score = score
			best = cell
	return best


func _defenders_in(world: World, c: City) -> int:
	var n := 0
	for u: Unit in world.units_at(c.cell):
		if u.owner == c.owner and world.is_military(u):
			n += 1
	return n


func _count_ability(world: World, p: Player, ability: String) -> int:
	var n := 0
	for u: Unit in world.units_of(p.id):
		if world.has_ability(u, ability):
			n += 1
	return n


func _military_count(world: World, p: Player) -> int:
	var n := 0
	for u: Unit in world.units_of(p.id):
		if world.is_military(u):
			n += 1
	return n


func _best_unit(world: World, c: City, stat: String) -> String:
	var best: String = ""
	var best_v := -1.0
	for ud: Dictionary in world.data.all("units"):
		if ud.get("domain", "land") != "land" or not world.can_produce(c, "unit", ud["id"]):
			continue
		var combat_ok: bool = true
		for ab: String in ud.get("abilities", []):
			if not ab in ["amphibious", "anti_air", "sam", "paradrop"]:
				combat_ok = false
		if not combat_ok or GameData.int_of(ud, "attack") <= 0:
			continue
		var v: float = float(GameData.int_of(ud, stat)) * 10.0 + float(GameData.int_of(ud, "moves")) - float(GameData.int_of(ud, "cost")) / 100.0
		if v > best_v:
			best_v = v
			best = ud["id"]
	return best


func _air_count(world: World, p: Player) -> int:
	var n := 0
	for u: Unit in world.units_of(p.id):
		if world.domain_of(u) == "air":
			n += 1
	return n


## What the victory goal wants this city to build, or {}.
func _goal_production(world: World, p: Player, c: City) -> Dictionary:
	match p.ai_goal:
		"science":
			for pr: String in ["satellite_launch", "moon_landing", "space_colony"]:
				if world.can_produce(c, "building", pr):
					return {"kind": "building", "id": pr}
			for did: String in ["campus", "spaceport"]:
				if world.can_produce(c, "district", did):
					var cell: Vector2i = _best_district_site(world, c, did)
					if cell.x >= 0:
						return {"kind": "district", "id": did, "cell": cell}
			for b: String in ["library", "university", "printing_house", "observatory", "research_lab"]:
				if world.can_produce(c, "building", b):
					return {"kind": "building", "id": b}
		"culture":
			if world.can_produce(c, "district", "theater"):
				var tc: Vector2i = _best_district_site(world, c, "theater")
				if tc.x >= 0:
					return {"kind": "district", "id": "theater", "cell": tc}
			for b2: String in ["amphitheater", "museum", "stadium", "cinema"]:
				if world.can_produce(c, "building", b2):
					return {"kind": "building", "id": b2}
		"religion":
			if world.can_produce(c, "district", "holy_site"):
				var hc: Vector2i = _best_district_site(world, c, "holy_site")
				if hc.x >= 0:
					return {"kind": "district", "id": "holy_site", "cell": hc}
			for b3: String in ["shrine", "temple", "monastery", "cathedral"]:
				if world.can_produce(c, "building", b3):
					return {"kind": "building", "id": b3}
		"conquest":
			if _military_count(world, p) < world.cities_of(p.id).size() * 4:
				var a: String = _best_unit(world, c, "attack")
				if not a.is_empty():
					return {"kind": "unit", "id": a}
		"diplomacy":
			for b4: String in ["marketplace", "bank", "stock_exchange"]:
				if world.can_produce(c, "building", b4):
					return {"kind": "building", "id": b4}
	return {}


func _best_air(world: World, c: City) -> String:
	var best := ""
	var best_a := 0
	for ud: Dictionary in world.data.all("units"):
		if (ud.get("abilities", []) as Array).has("missile"):
			continue
		if ud.get("domain", "land") == "air" and world.can_produce(c, "unit", ud["id"]) and GameData.int_of(ud, "attack") > best_a:
			best_a = GameData.int_of(ud, "attack")
			best = ud["id"]
	return best


func _unit_with_ability(world: World, c: City, ability: String, exclude: String = "") -> String:
	for ud: Dictionary in world.data.all("units"):
		var ab: Array = ud.get("abilities", [])
		if ab.has(ability) and (exclude.is_empty() or not ab.has(exclude)) and world.can_produce(c, "unit", ud["id"]):
			return ud["id"]
	return ""


## Whether there is a city site near this city; remembered for a few turns
## (the search is the most expensive part of a city's choice).
func _has_room(world: World, c: City) -> bool:
	var memo: Array = _room_memo.get(c.id, [])
	if not memo.is_empty() and world.turn - int(memo[0]) < 5:
		return bool(memo[1])
	var room: bool = _find_city_site(world, c.owner, c.cell, SITE_SEARCH_RADIUS).x >= 0
	_room_memo[c.id] = [world.turn, room]
	return room


var _room_memo: Dictionary = {}   # city id -> [turn checked, room]


# ---------------------------------------------------------------- units

func _move_unit(world: World, p: Player, u: Unit) -> void:
	if u.transport >= 0 or u.activity == "build":
		return
	if u.activity == "goto" and not u.goto_path.is_empty():
		world.continue_goto(u.id)
		u = world.unit(u.id)
		if u == null or u.moves_left <= 0:
			return
	if world.has_ability(u, "great_person"):
		_move_great_person(world, p, u)
	elif Religion.is_religious(world, u):
		Religion.ai_move(world, p, u)
	elif world.has_ability(u, "trade_route"):
		_move_trader(world, p, u)
	elif world.has_ability(u, "found_city"):
		_move_settler(world, p, u)
	elif not world.unit_def(u).get("survey", {}).is_empty() and not world.has_ability(u, "build_improvements"):
		_move_surveyor(world, p, u)
	elif world.has_ability(u, "build_improvements"):
		_move_worker(world, p, u)
	elif world.domain_of(u) == "air":
		_move_aircraft(world, p, u)
	elif world.domain_of(u) == "sea":
		_explore(world, p, u)
	elif world.is_military(u) or GameData.int_of(world.unit_def(u), "defense") > 0:
		_move_military(world, p, u)


func _move_settler(world: World, p: Player, u: Unit) -> void:
	if world.can_found_city(u) and (world.cities_of(p.id).is_empty() or _site_score(world, p.id, u.cell) >= 10):
		world.found_city(u.id)
		return
	var site: Vector2i = _find_city_site(world, p.id, u.cell, SITE_SEARCH_RADIUS)
	if site.x < 0:
		if world.can_found_city(u):
			world.found_city(u.id)
		return
	if site == u.cell:
		world.found_city(u.id)
		return
	if not world.set_goto(u.id, site):
		if world.can_found_city(u):
			world.found_city(u.id)
		return
	var u2: Unit = world.unit(u.id)
	if u2 != null and u2.cell == site:
		world.found_city(u2.id)


func _site_score(world: World, pid: int, cell: Vector2i) -> int:
	var score := 0
	for n: Vector2i in world.map.cells_in_radius(cell, 2):
		var own: int = world.owner_at(n)
		if own != World.NO_OWNER and own != pid:
			continue
		var y: Dictionary = Economy.tile_yields(world, n, world.player(pid), [])
		score += int(y["food"]) * 2 + int(y["shields"]) + int(y["trade"])
	if world.map.has_river(cell):
		score += 3
	return score


func _find_city_site(world: World, pid: int, from: Vector2i, radius: int) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_score := 0
	var min_d: int = world.data.rule_int("city.min_distance", 3)
	for cell: Vector2i in world.map.cells_in_radius(from, radius):
		if not world.is_land(cell) or world.map.terrain_at(cell) in ["mountains", "arctic", "snow_mountains", "volcano", "canyon"]:
			continue
		var own: int = world.owner_at(cell)
		if own != World.NO_OWNER and own != pid:
			continue
		if world.city_at(cell) != null or not world.district_id_at(cell).is_empty():
			continue
		var too_close := false
		for c: City in world.cities.values():
			if world.map.distance(c.cell, cell) < min_d + 1:
				too_close = true
				break
		if too_close:
			continue
		var score: int = _site_score(world, pid, cell) * 3 - world.map.distance(from, cell) * 2
		if score > best_score:
			best_score = score
			best = cell
	return best


## Great people act where they can; otherwise they go home. Generals stay with the capital's garrison.
func _move_great_person(world: World, p: Player, u: Unit) -> void:
	if GreatPeople.act(world, u.id):
		return
	var t: String = GreatPeople.type_of(world, u)
	var target: City = world.capital_of(p.id)
	if t == "prophet" and not p.religion.is_empty():
		var best_d := 1 << 20
		for c: City in world.cities.values():
			if c.religion == p.religion or world.player(c.owner).barbarian:
				continue
			# Own cities first, then the nearest foreign ones.
			var d: int = world.map.distance(u.cell, c.cell) + (0 if c.owner == p.id else 20)
			if d < best_d:
				best_d = d
				target = c
	elif t == "engineer":
		for c2: City in world.cities_of(p.id):
			if c2.production.get("kind", "") == "building" and bool(world.data.find("buildings", str(c2.production["id"])).get("wonder", false)):
				target = c2
				break
	if target == null:
		return
	if u.cell == target.cell:
		world.fortify(u.id)
	elif u.activity != "goto":
		world.set_goto(u.id, target.cell)


## Caravans and trade ships: open a route where they stand, else go to the best city.
func _move_trader(world: World, p: Player, u: Unit) -> void:
	if Trade.can_open(world, u):
		Trade.open_route(world, u.id)
		return
	var best: Array = Trade.best_destination(world, u)
	if best.is_empty():
		world.disband(u.id)
		return
	var dest: City = best[0]
	if u.activity != "goto" or u.goto_path.is_empty() or u.goto_path.back() != dest.cell:
		if not world.set_goto(u.id, dest.cell):
			world.disband(u.id)
			return
	var u2: Unit = world.unit(u.id)
	if u2 != null and Trade.can_open(world, u2):
		Trade.open_route(world, u2.id)


func _move_worker(world: World, p: Player, u: Unit) -> void:
	# Improve the tile we stand on if it is worked by one of our cities.
	var here_imp: String = _wanted_improvement(world, u, u.cell)
	if not here_imp.is_empty():
		world.start_build(u.id, here_imp)
		return
	# Every third worker is a pipe crew while a deposit waits for a pipeline.
	if u.id % 3 == 0 and _lay_pipe(world, p, u):
		return
	var best := Vector2i(-1, -1)
	var best_d := 999
	for c: City in world.cities_of(p.id):
		for cell: Vector2i in c.worked:
			if world.units_at(cell).size() > 0:
				continue
			var d: int = world.map.distance(u.cell, cell)
			if d < best_d and not _wanted_improvement(world, u, cell).is_empty():
				best_d = d
				best = cell
	# Deep deposits wait for a quarry whether or not the tile is worked yet.
	for qc: Vector2i in _quarry_sites(world, p, u):
		var qd: int = world.map.distance(u.cell, qc) - 2   # quarries come first
		if qd < best_d and world.units_at(qc).is_empty():
			best_d = qd
			best = qc
	if best.x >= 0:
		world.set_goto(u.id, best)
		var u2: Unit = world.unit(u.id)
		if u2 != null and u2.cell == best and u2.moves_left > 0:
			var imp: String = _wanted_improvement(world, u2, best)
			if not imp.is_empty():
				world.start_build(u2.id, imp)
	elif not _move_surveyor(world, p, u):
		world.fortify(u.id)


## The deep quarry improvement a worker could dig on a cell, or "".
func _quarry_at(world: World, u: Unit, cell: Vector2i) -> String:
	if not Deposits.quarry_site(world, u.owner, cell) or Deposits.has_quarry(world, cell):
		return ""
	var probe := Unit.new()
	probe.type = u.type
	probe.owner = u.owner
	probe.cell = cell
	for imp: Dictionary in world.data.all("improvements"):
		if bool(imp.get("deep_extraction", false)) and world.can_build_improvement(probe, str(imp["id"])):
			return str(imp["id"])
	return ""


## Own cells with a known deep deposit and no quarry yet.
func _quarry_sites(world: World, p: Player, u: Unit) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c: Vector2i in p.discovered:
		if world.owner_at(c) == p.id and Deposits.needs_quarry(world, c) and not _quarry_at(world, u, c).is_empty():
			out.append(c)
	return out


## Walks to the next pipeline segment the empire needs and starts it.
func _lay_pipe(world: World, p: Player, u: Unit) -> bool:
	var job: Array = Pipelines.ai_pipe_job(world, p.id, u.cell)
	if job.is_empty():
		return false
	var cell: Vector2i = job[0]
	if cell == u.cell:
		return world.start_build(u.id, str(job[1]))
	if not world.set_goto(u.id, cell):
		return false
	var u2: Unit = world.unit(u.id)
	if u2 != null and u2.cell == cell and u2.moves_left > 0:
		world.start_build(u2.id, str(job[1]))
	return true


## Surveys own territory that was not surveyed to this unit's depth yet.
## Returns false when there is nothing left to survey nearby.
func _move_surveyor(world: World, p: Player, u: Unit) -> bool:
	var sv: Dictionary = world.unit_def(u).get("survey", {})
	if sv.is_empty():
		return false
	var depth: int = int(sv.get("depth", 1))
	if int(p.surveyed.get(u.cell, -1)) < depth and world.owner_at(u.cell) == p.id:
		world.survey(u.id)
		return true
	var best := Vector2i(-1, -1)
	var best_d := 999
	for c: City in world.cities_of(p.id):
		for cell: Vector2i in world.map.cells_in_radius(c.cell, c.border_radius):
			if world.owner_at(cell) != p.id or int(p.surveyed.get(cell, -1)) >= depth or not world.is_land(cell):
				continue
			var d: int = world.map.distance(u.cell, cell)
			if d < best_d:
				best_d = d
				best = cell
	if best.x < 0:
		if not world.has_ability(u, "build_improvements"):
			world.fortify(u.id)
		return false
	world.set_goto(u.id, best)
	var u2: Unit = world.unit(u.id)
	if u2 != null and u2.cell == best and u2.moves_left > 0:
		world.survey(u2.id)
	return true


func _wanted_improvement(world: World, u: Unit, cell: Vector2i) -> String:
	if world.tile_city_id(cell) < 0 or world.owner_at(cell) != u.owner:
		return ""
	var quarry: String = _quarry_at(world, u, cell)
	if not quarry.is_empty():
		return quarry
	var worked := false
	for c: City in world.cities_of(u.owner):
		if c.worked.has(cell):
			worked = true
	if not worked:
		return ""
	var probe := Unit.new()
	probe.type = u.type
	probe.owner = u.owner
	probe.cell = cell
	var tid: String = world.map.terrain_at(cell)
	var order: Array[String] = ["road", "farm", "mine"]
	if tid in ["hills", "mountains"]:
		order = ["mine", "farm", "road"]
	for imp: String in order:
		var imp_def: Dictionary = world.data.find("improvements", imp)
		if world.map.improvement_at(cell, str(imp_def.get("layer", ""))) != "":
			continue
		if not (imp_def.get("bonus", {}) as Dictionary).has(tid):
			continue
		if world.can_build_improvement(probe, imp):
			return imp
	# Power plants (wind, solar, nuclear) for cities short of energy.
	var plant: String = PowerGrid.ai_plant(world, probe, cell)
	if not plant.is_empty():
		return plant
	# A watchtower (or a signal fire) on a worked hill, spaced from other posts.
	var post: String = WatchPosts.ai_post(world, probe, cell)
	if not post.is_empty():
		return post
	# Plant luxuries the empire lacks.
	if world.map.resource_at(cell).is_empty() and Trade.luxury_count(world, u.owner) < 4:
		var have: Dictionary = Trade.resources(world, u.owner)
		for pl: Dictionary in world.data.all("improvements"):
			if pl.has("plantation") and int(have.get(str(pl["plantation"]), 0)) == 0:
				if world.can_build_improvement(probe, str(pl["id"])):
					return str(pl["id"])
	# Make worked swamps and jungles farmable.
	if tid == "swamp" and world.can_build_improvement(probe, "drain_swamp"):
		return "drain_swamp"
	if tid == "jungle" and world.can_build_improvement(probe, "clear_forest"):
		return "clear_forest"
	# Bridge a road over a river, then upgrade roads when a better one is known.
	for br: Dictionary in world.data.all("improvements"):
		if br["layer"] == "bridge" and world.can_build_improvement(probe, str(br["id"])):
			return str(br["id"])
	for up: Dictionary in world.data.all("improvements"):
		if up["layer"] == "road" and up.has("upgrades_from") and world.can_build_improvement(probe, str(up["id"])):
			return str(up["id"])
	return ""


## Aircraft strike the weakest enemy in half their range, then fly back to
## the nearest base; with nothing to hit they stay home.
func _move_aircraft(world: World, p: Player, u: Unit) -> void:
	var reach: int = world.full_moves(u) / Unit.MP / 2
	if world.is_air_base(u.cell, p.id, u) and world.in_war(p.id):
		var best := Vector2i(-1, -1)
		var best_c := 0.0
		for c: Vector2i in world.map.cells_in_radius(u.cell, reach):
			if not world.has_enemy_unit(c, p.id):
				continue
			var ch: float = Combat.win_chance(world, u, c)
			if ch > best_c and ch >= 0.45:
				best_c = ch
				best = c
		if best.x >= 0:
			var path: Array[Vector2i] = Pathfinder.find(world, u, best, 2000)
			for step: Vector2i in path:
				if world.unit(u.id) == null or u.moves_left <= 0:
					return
				if world.move_unit(u.id, step) != "moved":
					break
	var u2: Unit = world.unit(u.id)
	if u2 != null and world.is_air_base(u2.cell, p.id, u2) and u2.moves_left > 0 and world.in_war(p.id):
		# Rebase to our city closest to the enemy.
		var front: City = null
		var fd := 1 << 20
		for oc: City in world.cities_of(p.id):
			for ec: City in world.cities.values():
				if p.is_at_war(ec.owner):
					var d0: int = world.map.distance(oc.cell, ec.cell)
					if d0 < fd:
						fd = d0
						front = oc
		if front != null and front.cell != u2.cell and world.map.distance(u2.cell, front.cell) <= world.full_moves(u2) / Unit.MP:
			world.set_goto(u2.id, front.cell)
			return
	if u2 == null or world.is_air_base(u2.cell, p.id, u2):
		if u2 != null:
			world.sentry(u2.id)
		return
	var home: Vector2i = Vector2i(-1, -1)
	var hd := 999
	for c2: City in world.cities_of(p.id):
		var d: int = world.map.distance(u2.cell, c2.cell)
		if d < hd:
			hd = d
			home = c2.cell
	if home.x >= 0:
		world.set_goto(u2.id, home)


func _move_military(world: World, p: Player, u: Unit) -> void:
	# 1. Defend our cities.
	var needy: City = null
	var needy_d := 999
	for c: City in world.cities_of(p.id):
		var d: int = world.map.distance(u.cell, c.cell)
		if _defenders_in(world, c) < world.data.rule_int("ai.defenders_per_city", 2) and d < needy_d:
			if c.cell == u.cell:
				world.fortify(u.id)
				return
			needy = c
			needy_d = d
	if needy != null and GameData.int_of(world.unit_def(u), "defense") >= GameData.int_of(world.unit_def(u), "attack"):
		world.set_goto(u.id, needy.cell)
		var u0: Unit = world.unit(u.id)
		if u0 != null and u0.cell == needy.cell:
			world.fortify(u0.id)
		return
	# 2. Attack enemies when at war.
	if world.in_war(p.id) and GameData.int_of(world.unit_def(u), "attack") > 0:
		var target: Vector2i = _find_target(world, p, u)
		if target.x >= 0:
			_attack_towards(world, u, target)
			return
	# 2b. Hunt bandits on or near our land.
	if GameData.int_of(world.unit_def(u), "attack") > 0:
		var band: Vector2i = _nearest_bandit(world, p, u)
		if band.x >= 0:
			_attack_towards(world, u, band)
			return
	# 3. Explore with a few units.
	if _explorers(world, p) < world.data.rule_int("ai.explore_units", 1) or u.activity == "explore":
		u.activity = "explore"
		_explore(world, p, u)
		return
	# 4. Otherwise guard the nearest city.
	if needy != null:
		world.set_goto(u.id, needy.cell)
		return
	var city: City = world.city_at(u.cell)
	if city != null and city.owner == p.id:
		world.fortify(u.id)
		return
	var nearest: City = null
	var nd := 999
	for c2: City in world.cities_of(p.id):
		var d2: int = world.map.distance(u.cell, c2.cell)
		if d2 < nd:
			nd = d2
			nearest = c2
	if nearest != null:
		world.set_goto(u.id, nearest.cell)
	else:
		world.fortify(u.id)


func _nearest_bandit(world: World, p: Player, u: Unit) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_d := 6
	for other: Player in world.players:
		if not other.barbarian:
			continue
		for b: Unit in world.units_of(other.id):
			var d: int = world.map.distance(b.cell, u.cell)
			if d < best_d and (world.owner_at(b.cell) == p.id or d <= 2):
				best_d = d
				best = b.cell
	return best


func _explorers(world: World, p: Player) -> int:
	var n := 0
	for u: Unit in world.units_of(p.id):
		if u.activity == "explore":
			n += 1
	return n


func _find_target(world: World, p: Player, u: Unit) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_score := -1.0
	for cell: Vector2i in world.map.cells_in_radius(u.cell, ATTACK_SEARCH_RADIUS):
		var c: City = world.city_at(cell)
		var enemy_units: Array[Unit] = world.units_at(cell)
		var hostile := false
		if c != null and p.is_at_war(c.owner):
			hostile = true
		for e: Unit in enemy_units:
			if p.is_at_war(e.owner):
				hostile = true
		if not hostile or not world.is_land(cell):
			continue
		var chance: float = Combat.win_chance(world, u, cell)
		if chance < MIN_ATTACK_CHANCE and not (c != null and enemy_units.is_empty()):
			continue
		var score: float = chance * 10.0 - float(world.map.distance(u.cell, cell)) * 0.5 + (5.0 if c != null else 0.0)
		if score > best_score:
			best_score = score
			best = cell
	return best


func _attack_towards(world: World, u: Unit, target: Vector2i) -> void:
	var path: Array[Vector2i] = Pathfinder.find(world, u, target)
	var guard := 0
	while not path.is_empty() and guard < 10:
		guard += 1
		var cur: Unit = world.unit(u.id)
		if cur == null or cur.moves_left <= 0:
			return
		var res: String = world.move_unit(u.id, path[0])
		if res == "moved":
			path.remove_at(0)
		else:
			return


func _explore(world: World, p: Player, u: Unit) -> void:
	var guard := 0
	while guard < 6:
		guard += 1
		var cur: Unit = world.unit(u.id)
		if cur == null or cur.moves_left <= 0:
			return
		var best := Vector2i(-1, -1)
		var best_score := -1
		for n: Vector2i in world.map.neighbors(cur.cell):
			if world.step_cost(cur, cur.cell, n) < 0 or world.blocked_for(cur, n):
				continue
			var unknown := 0
			for c: Vector2i in world.map.cells_in_radius(n, 2):
				if p.visibility[world.map.index_of(c)] == Player.VIS_UNKNOWN:
					unknown += 1
			var score: int = unknown * 10 + world.rng.randi_range(0, 5)
			if score > best_score:
				best_score = score
				best = n
		if best.x < 0 and best.y < 0:
			return
		if best_score < 10:
			cur.activity = ""
			return
		if world.move_unit(cur.id, best) != "moved":
			return


func _biggest_city(world: World, p: Player) -> City:
	var best: City = null
	for c: City in world.cities_of(p.id):
		if best == null or c.size > best.size:
			best = c
	return best


func _district_in_progress(c: City, did: String) -> bool:
	return c.production.get("kind", "") == "district" and c.production.get("id", "") == did
