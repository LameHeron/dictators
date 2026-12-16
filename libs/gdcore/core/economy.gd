class_name Economy
extends RefCounted
## City economy: tile yields, districts with adjacency, specialists, trade split,
## corruption, happiness, growth and production. Pure functions over World.

const BASE_YIELDS: Array[String] = ["food", "shields", "trade"]
const ALL_YIELDS: Array[String] = ["food", "shields", "trade", "science", "gold", "culture", "faith", "luxury"]


static func empty_yields() -> Dictionary:
	var d: Dictionary = {}
	for y: String in ALL_YIELDS:
		d[y] = 0
	return d


static func add_yields(into: Dictionary, add: Dictionary, mult: int = 1) -> void:
	for k: String in add:
		into[k] = int(into.get(k, 0)) + int(add[k]) * mult


## Yields of a plain tile (no district) for a player, with improvements, river,
## resources and tile modifiers. is_center gives the city center its free road and
## irrigation and the minimum yields.
static func tile_yields(world: World, cell: Vector2i, player: Player, effects: Array[Dictionary], is_center: bool = false) -> Dictionary:
	var data: GameData = world.data
	var map: HexMap = world.map
	var out: Dictionary = {"food": 0, "shields": 0, "trade": 0}
	var tid: String = map.terrain_at(cell)
	var terrain: Dictionary = data.find("terrain", tid)
	if terrain.is_empty():
		return out
	if map.natural_wonders.has(map.wrap_cell(cell)):
		return NaturalWonders.tile_yields(world, cell, player)
	if world.fallout.has(map.wrap_cell(cell)):
		return out
	add_yields(out, terrain.get("yields", {}))
	var rid: String = map.resource_at(cell)
	if not rid.is_empty() and Deposits.yields_bonus(world, player.id if player != null else -1, cell) \
			and not (world.timers.has(map.wrap_cell(cell)) and map.improvement_at(cell, "land").begins_with("plantation_")):
		var rb: Dictionary = data.find("resources", rid).get("bonus", {})
		if Trade.crop_climate_ok(world, cell, rid):
			add_yields(out, rb)
		else:
			for ry: String in rb:
				out[ry] = int(out.get(ry, 0)) + int(rb[ry]) / 2
	if map.has_river(cell):
		add_yields(out, data.find("features", "river").get("bonus", {}))
	# Some terrain (volcanic ash) enriches the land around it.
	if world.is_land(cell):
		for n: Vector2i in map.neighbors(cell):
			var nb: Dictionary = data.find("terrain", map.terrain_at(n)).get("neighbor_bonus", {})
			if not nb.is_empty():
				add_yields(out, nb)
	if not map.natural_wonders.is_empty():
		add_yields(out, NaturalWonders.neighbor_yields(world, cell))
	if map.deltas.has(map.wrap_cell(cell)):
		add_yields(out, data.find("features", "delta").get("bonus", {}))
	var layers: Dictionary = map.improvements_at(cell)
	var applied: Dictionary = {}
	for layer: String in layers:
		applied[layers[layer]] = true
	if is_center:
		for imp: Dictionary in data.all("improvements"):
			if (imp["layer"] == "road" and not imp.has("upgrades_from")) or (imp.get("requires_water", false) and imp.get("bonus", {}).has(tid)):
				applied[imp["id"]] = true
	for imp_id: String in applied:
		var imp: Dictionary = data.find("improvements", imp_id)
		var bonus: Dictionary = imp.get("bonus", {})
		if bonus.has(tid):
			add_yields(out, bonus[tid])
	if world.is_land(cell):
		out["food"] = maxi(0, int(out["food"]) + LivingMap.fertility_food(world, cell, int(out["food"])))
	for e: Dictionary in Modifiers.of_kind(effects, "tile_yield"):
		if e.has("terrain") and not (e["terrain"] as Array).has(tid):
			continue
		var y: String = str(e.get("yield", "food"))
		if int(out.get(y, 0)) >= int(e.get("min", 0)):
			out[y] = int(out.get(y, 0)) + int(e["value"])
	for e: Dictionary in Modifiers.of_kind(effects, "tile_penalty"):
		var threshold: int = int(e.get("threshold", 2))
		for y: String in BASE_YIELDS:
			if int(out[y]) > threshold:
				out[y] = int(out[y]) - int(e["value"])
	if is_center:
		var mins: Dictionary = data.rule("city.center_min_yields", {})
		for y: String in mins:
			out[y] = maxi(int(out.get(y, 0)), int(mins[y]))
	return out


## Yields of a district tile: base yields plus adjacency bonuses.
## Returns { yields, adjacency: [ { yield, amount, match, id } ] }.
static func district_yields(world: World, city: City, cell: Vector2i, district_id: String) -> Dictionary:
	var data: GameData = world.data
	var dist: Dictionary = data.find("districts", district_id)
	var out: Dictionary = {}
	add_yields(out, dist.get("yields", {}))
	var details: Array = []
	var neighbors: Array[Vector2i] = world.map.neighbors(cell)
	for adj: Dictionary in dist.get("adjacency", []):
		var match_kind: String = adj["match"]
		var count := 0
		if match_kind == "river":
			count = 1 if world.map.has_river(cell) else 0
		else:
			for n: Vector2i in neighbors:
				match match_kind:
					"terrain":
						if world.map.terrain_at(n) == adj["id"]:
							count += 1
					"resource":
						if world.map.resource_at(n) == adj["id"]:
							count += 1
					"district":
						if world.district_id_at(n) == adj["id"]:
							count += 1
					"any_district":
						if not world.district_id_at(n).is_empty() and world.district_id_at(n) != "city_center":
							count += 1
					"city_center":
						if world.city_at(n) != null:
							count += 1
		var per: int = maxi(1, int(adj.get("per", 1)))
		var bonus: int = (count / per) * int(adj["amount"])
		if bonus != 0:
			var y: String = adj["yield"]
			out[y] = int(out.get(y, 0)) + bonus
			details.append({"yield": y, "amount": bonus, "match": match_kind, "id": adj.get("id", "")})
	return {"yields": out, "adjacency": details}


## Number of specialist slots of each kind in a city (districts + buildings).
static func specialist_slots(world: World, city: City) -> Dictionary:
	var data: GameData = world.data
	var slots: Dictionary = {}
	for sp: Dictionary in data.all("specialists"):
		slots[sp["id"]] = 999 if bool(sp.get("always_available", false)) else 0
	for c: Vector2i in city.districts:
		var dist: Dictionary = data.find("districts", city.districts[c])
		var s: Dictionary = dist.get("specialists", {})
		for k: String in s:
			if int(slots.get(k, 0)) < 999:
				slots[k] = int(slots.get(k, 0)) + int(s[k])
	for b: String in city.buildings:
		var s2: Dictionary = data.find("buildings", b).get("specialists", {})
		for k: String in s2:
			if int(slots.get(k, 0)) < 999:
				slots[k] = int(slots.get(k, 0)) + int(s2[k])
	return slots


static func housing(world: World, city: City, effects: Array[Dictionary]) -> int:
	return world.data.rule_int("city.base_housing", 6) + Modifiers.total(effects, "housing")


## Food a city needs to grow. birth_pct: its birth rate (StatePolicy.birth), 100 = normal.
static func growth_box(world: World, city: City, birth_pct: int = 100) -> int:
	var box: int = world.data.rule_int("city.food_box_base", 15) + world.data.rule_int("city.food_box_per_size", 8) * city.size
	box = box * Climate.growth_box_pct(world, city) / 100
	return maxi(1, box * 100 / maxi(1, birth_pct))


## Full report for a city. Keys:
##   totals: yields after everything; breakdown: [ [yield, label_key, detail, value] ]
##   food_upkeep, food_surplus, shield_upkeep, shield_surplus, corruption,
##   happy, content, unhappy, disorder, housing, growth_box, birth (StatePolicy.birth),
##   tiles: { cell: yields }
static func compute(world: World, city: City, effects: Array[Dictionary] = []) -> Dictionary:
	var data: GameData = world.data
	var player: Player = world.player(city.owner)
	if effects.is_empty():
		effects = Modifiers.city_effects(world, city)
	var totals: Dictionary = empty_yields()
	var breakdown: Array = []
	var tiles: Dictionary = {}

	# Center and worked tiles.
	var center: Dictionary = tile_yields(world, city.cell, player, effects, true)
	tiles[city.cell] = center
	add_yields(totals, center)
	_bd(breakdown, center, "bd_center", "")
	var worked_sum: Dictionary = {}
	for c: Vector2i in city.worked:
		var ty: Dictionary = tile_yields(world, c, player, effects)
		tiles[c] = ty
		add_yields(worked_sum, ty)
	add_yields(totals, worked_sum)
	_bd(breakdown, worked_sum, "bd_tiles", str(city.worked.size()))

	# Districts.
	for c: Vector2i in city.districts:
		var did: String = city.districts[c]
		var dy: Dictionary = district_yields(world, city, c, did)
		var y2: Dictionary = dy["yields"]
		tiles[c] = y2
		add_yields(totals, y2)
		_bd(breakdown, y2, "bd_districts", did)

	# Specialists.
	for sp_id: String in city.specialists:
		var count: int = int(city.specialists[sp_id])
		if count <= 0:
			continue
		var sy: Dictionary = (data.find("specialists", sp_id).get("yields", {}) as Dictionary).duplicate()
		for e: Dictionary in Modifiers.of_kind(effects, "specialist_yield"):
			if e.get("specialist", "") == sp_id:
				sy[e["yield"]] = int(sy.get(e["yield"], 0)) + int(e["value"])
		var scaled: Dictionary = {}
		add_yields(scaled, sy, count)
		add_yields(totals, scaled)
		_bd(breakdown, scaled, "bd_specialists", sp_id)

	# Flat yields from buildings, civics, beliefs...
	for e: Dictionary in Modifiers.of_kind(effects, "yield_flat"):
		var y: String = e["yield"]
		totals[y] = int(totals[y]) + int(e["value"])
		breakdown.append([y, "bd_effects", "%s:%s" % [e.get("source_type", ""), e.get("source", "")], int(e["value"])])
	if city.has_building(world.palace_id()) and not player.religion.is_empty():
		var followers: int = world.religion_followers(player.religion)
		var rel: Dictionary = world.religions.get(player.religion, {})
		for b: String in rel.get("beliefs", []):
			for e: Dictionary in data.find("beliefs", b).get("effects", []):
				if e.get("kind", "") == "yield_per_follower" and followers > 0:
					var v: int = int(e["value"]) * followers
					totals[e["yield"]] = int(totals[e["yield"]]) + v
					breakdown.append([e["yield"], "bd_effects", "beliefs:" + b, v])

	# Oil delivered by pipelines and tankers.
	var oil: int = Pipelines.city_shields(world, city)
	if oil > 0:
		totals["shields"] = int(totals["shields"]) + oil
		breakdown.append(["shields", "bd_pipelines", "", oil])

	# Trade routes pay gold to both cities.
	var tgold: int = Trade.city_gold(world, city)
	if tgold != 0:
		totals["gold"] = int(totals["gold"]) + tgold
		breakdown.append(["gold", "bd_trade_routes", "", tgold])

	# Corruption and the trade split.
	var corruption: int = corruption_of(world, city, int(totals["trade"]), effects)
	var trade: int = int(totals["trade"]) - corruption
	if corruption > 0:
		breakdown.append(["trade", "bd_corruption", "", -corruption])
	var birth: Dictionary = StatePolicy.birth(world, city, effects, trade)
	var sci: int = trade * player.science_rate / 100
	var lux: int = trade * player.luxury_rate / 100
	var gold: int = trade - sci - lux
	totals["science"] = int(totals["science"]) + sci
	totals["luxury"] = int(totals["luxury"]) + lux
	totals["gold"] = int(totals["gold"]) + gold
	breakdown.append(["science", "bd_trade_split", "%d%%" % player.science_rate, sci])
	breakdown.append(["luxury", "bd_trade_split", "%d%%" % player.luxury_rate, lux])
	breakdown.append(["gold", "bd_trade_split", "%d%%" % player.tax_rate(), gold])

	# Percent bonuses.
	for y: String in ["shields", "science", "gold", "culture", "faith", "luxury", "food"]:
		var pct: int = Modifiers.total(effects, "yield_pct", {"yield": y})
		if pct != 0:
			var extra: int = int(totals[y]) * pct / 100
			totals[y] = int(totals[y]) + extra
			breakdown.append([y, "bd_percent", "%+d%%" % pct, extra])

	# State support: wavering and unrest cost yields, loyal cities make culture.
	var spct: int = Support.yield_pct(world, city)
	if spct != 0:
		for y2: String in ["shields", "science", "gold"]:
			var cut: int = int(totals[y2]) * spct / 100
			if cut != 0:
				totals[y2] = int(totals[y2]) + cut
				breakdown.append([y2, "bd_support", "%d%%" % spct, cut])
	elif city.support >= world.data.rule_int("support.loyal_from", 80):
		totals["culture"] = int(totals["culture"]) + 1
		breakdown.append(["culture", "bd_support", "", 1])

	# Upkeep.
	var supported: Array[Unit] = world.units_supported_by(city)
	var free: int = Modifiers.value(effects, "free_upkeep", 0)
	var shield_upkeep: int = 0
	var settlers_food: int = 0
	var paid := 0
	for u: Unit in supported:
		var ud: Dictionary = data.find("units", u.type)
		if (ud.get("abilities", []) as Array).has("found_city"):
			settlers_food += data.rule_int("economy.settlers_food_upkeep", 1)
		paid += 1
	shield_upkeep = maxi(0, paid - free)
	var food_upkeep: int = city.size * data.rule_int("city.food_per_citizen", 2) + settlers_food
	breakdown.append(["food", "bd_consumption", str(city.size), -food_upkeep])
	if shield_upkeep > 0:
		breakdown.append(["shields", "bd_upkeep", str(paid), -shield_upkeep])

	# Happiness.
	var mood: Dictionary = happiness(world, city, effects, int(totals["luxury"]))
	var disorder: bool = bool(mood["disorder"])
	var shield_surplus: int = int(totals["shields"]) - shield_upkeep
	if disorder:
		breakdown.append(["shields", "bd_disorder", "", -maxi(0, shield_surplus)])
		shield_surplus = mini(shield_surplus, 0)
		for y: String in ["science", "gold", "culture"]:
			totals[y] = 0
	return {
		"totals": totals, "breakdown": breakdown, "tiles": tiles,
		"food_upkeep": food_upkeep, "food_surplus": int(totals["food"]) - food_upkeep,
		"shield_upkeep": shield_upkeep, "shield_surplus": shield_surplus,
		"corruption": corruption,
		"happy": mood["happy"], "content": mood["content"], "unhappy": mood["unhappy"],
		"disorder": disorder, "housing": housing(world, city, effects), "growth_box": growth_box(world, city, int(birth["pct"])),
		"birth": birth,
	}


static func _bd(breakdown: Array, yields: Dictionary, label: String, detail: String) -> void:
	for y: String in yields:
		if int(yields[y]) != 0:
			breakdown.append([y, label, detail, int(yields[y])])


static func corruption_of(world: World, city: City, trade: int, effects: Array[Dictionary]) -> int:
	var pct: int = Modifiers.value(effects, "corruption_pct", 0) - Modifiers.total(effects, "corruption_reduction")
	if pct <= 0 or trade <= 0:
		return 0
	var capital: City = world.capital_of(city.owner)
	var full: int = maxi(1, world.data.rule_int("economy.corruption_distance", 12))
	var factor: float = 1.0
	if capital != null:
		factor = minf(1.0, float(world.map.distance(city.cell, capital.cell)) / float(full))
	if capital == city:
		return 0
	return int(float(trade) * float(mini(pct, 100)) / 100.0 * factor)


## Civ 1 style happiness: the first N working citizens are content, the rest unhappy;
## luxury makes content citizens happy, then unhappy ones content.
static func happiness(world: World, city: City, effects: Array[Dictionary], luxury: int) -> Dictionary:
	var data: GameData = world.data
	var workers: int = maxi(0, city.size - city.specialist_count())
	var step: int = maxi(1, data.rule_int("city.empire_size_step", 8))
	var base: int = maxi(0, data.rule_int("city.content_base", 4) - world.cities_of(city.owner).size() / step)
	var content_cap: int = base + Modifiers.total(effects, "content")
	content_cap -= Climate.disease_unhappy(world, city)
	content_cap += Trade.luxury_content(world, city.owner)
	var content: int = clampi(content_cap, 0, workers)
	var unhappy: int = workers - content
	var war_unhappy: int = Modifiers.total(effects, "war_unhappiness")
	if war_unhappy > 0:
		var away: int = world.military_units_abroad(city)
		var extra: int = mini(content, away * war_unhappy)
		content -= extra
		unhappy += extra
	var happy := 0
	var lux_units: int = luxury / maxi(1, data.rule_int("city.luxury_per_content", 2))
	while lux_units > 0 and (content > 0 or unhappy > 0):
		if content > 0:
			content -= 1
			happy += 1
		else:
			unhappy -= 1
			content += 1
		lux_units -= 1
	return {"happy": happy, "content": content, "unhappy": unhappy, "disorder": unhappy > happy}


## Tiles the city may work: within its border radius and the work radius, owned by
## this city, not a district or another city, and not occupied by an enemy.
static func workable_tiles(world: World, city: City) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var radius: int = mini(city.border_radius, world.data.rule_int("city.work_radius", 3))
	for c: Vector2i in world.map.cells_in_radius(city.cell, radius):
		if c == city.cell or city.districts.has(c):
			continue
		if world.tile_city_id(c) != city.id:
			continue
		if world.has_enemy_unit(c, city.owner):
			continue
		out.append(c)
	return out


## Score used by the governor to pick tiles: food first while the city can grow.
static func tile_score(y: Dictionary, wants_food: bool) -> int:
	var f: int = int(y.get("food", 0))
	var s: int = int(y.get("shields", 0))
	var t: int = int(y.get("trade", 0))
	return (f * (4 if wants_food else 3)) + s * 3 + t * 2


## Re-assigns all citizens: specialists stay, the rest work the best free tiles,
## leftover citizens become entertainers.
static func auto_assign(world: World, city: City) -> void:
	var player: Player = world.player(city.owner)
	var effects: Array[Dictionary] = Modifiers.city_effects(world, city)
	var slots: Dictionary = specialist_slots(world, city)
	# Drop specialists over their slot limits.
	for k: String in city.specialists.keys():
		city.specialists[k] = mini(int(city.specialists[k]), int(slots.get(k, 0)))
		if int(city.specialists[k]) <= 0:
			city.specialists.erase(k)
	city.worked.clear()
	var candidates: Array[Vector2i] = workable_tiles(world, city)
	var taken: Dictionary = world.tiles_worked_by_others(city)
	var scored: Array = []
	var wants_food: bool = city.size < housing(world, city, effects)
	for c: Vector2i in candidates:
		if taken.has(c):
			continue
		scored.append([tile_score(tile_yields(world, c, player, effects), wants_food), c])
	scored.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
	var free_citizens: int = city.size - city.specialist_count()
	for entry: Array in scored:
		if free_citizens <= 0:
			break
		city.worked.append(entry[1])
		free_citizens -= 1
	if free_citizens > 0:
		var best_sp: String = _best_free_specialist(world, city, slots)
		city.specialists[best_sp] = int(city.specialists.get(best_sp, 0)) + free_citizens


static func _best_free_specialist(world: World, city: City, slots: Dictionary) -> String:
	for sp: Dictionary in world.data.all("specialists"):
		var id: String = sp["id"]
		if bool(sp.get("always_available", false)):
			continue
		if int(slots.get(id, 0)) - int(city.specialists.get(id, 0)) > 0:
			return id
	for sp2: Dictionary in world.data.all("specialists"):
		if bool(sp2.get("always_available", false)):
			return sp2["id"]
	return "entertainer"


## Production cost of an item, in shields.
static func cost_of(world: World, kind: String, id: String) -> int:
	var type_name: String = {"unit": "units", "building": "buildings", "district": "districts"}.get(kind, "")
	return maxi(1, GameData.int_of(world.data.find(type_name, id), "cost", 1) * world.speed_pct() / 100)


## Shields added to production this turn, with production_pct bonuses for the target kind.
static func production_gain(surplus: int, kind: String, effects: Array[Dictionary], wonder: bool = false) -> int:
	if surplus <= 0:
		return surplus
	var pct := 0
	for e: Dictionary in Modifiers.of_kind(effects, "production_pct"):
		var target: String = str(e.get("target", "any"))
		if target == kind or target == "any" or (target == "wonder" and wonder):
			pct += int(e["value"])
	return surplus + surplus * pct / 100


static func buy_cost(world: World, city: City) -> int:
	if city.production.is_empty():
		return 0
	var cost: int = cost_of(world, str(city.production["kind"]), str(city.production["id"]))
	var remaining: int = maxi(0, cost - city.shields)
	var price: int = remaining * world.data.rule_int("city.buy_cost_per_shield", 2)
	if city.shields == 0:
		price *= world.data.rule_int("city.buy_cost_empty_multiplier", 2)
	return price
