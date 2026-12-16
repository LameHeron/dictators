class_name Modifiers
extends RefCounted
## The effect engine. Every tree (techs, civics, governments, beliefs) and every
## building or district describes its influence as a list of effects in YAML:
##   { kind: yield_pct, yield: science, value: 50 }
## This class collects the effects that apply to a player or a city, and sums them.
##
## Effect kinds (see assets/schemas/common.schema.json):
##   yield_flat, yield_pct          - per city, by yield
##   tile_yield                     - per worked tile; optional terrain list and min (tile already has >= min)
##   tile_penalty                   - yields above threshold lose value (Civ 1 despotism)
##   unit_strength_pct              - stat attack|defense, optional domain
##   housing, content               - per city
##   free_upkeep, corruption_pct, corruption_reduction, war_unhappiness - player level
##   production_pct                 - target unit|building|district|any
##   specialist_yield               - extra yield for one specialist kind
##   religion_pressure, city_defense_pct, veteran_units - per city
##   unit_moves                     - extra moves for a domain
##   yield_per_follower             - founder belief: capital yield per following city
##   policy_slot                    - civic: one more government slot of a kind (core/policies.gd)
##   missionary_strength_pct, spread_radius, religious_charges - enhancer beliefs (core/religion.gd)
##   growth_pct                     - birth rate: food a city needs to grow scales by 100/(100+value)
##   war_support                    - state support in every city while the owner is at war
##   revolt_pct                     - change of the chance that tiles revolt (core/revolts.gd)
##   great_people_pct               - great person points
## Player level also takes the active policy cards, the enhancer beliefs of the
## player's religion, the taxation level (core/taxes.gd) and the state policy
## axes (core/state_policy.gd).
## Effects marked capital_only apply only in the capital; scope: player on a
## building spreads it to every city of the owner.

const PLAYER_SOURCES: Array[String] = ["techs", "civics"]


## Effects that apply at player level (government, techs, civics, player-scope buildings).
static func player_effects(world: World, player: Player) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var data: GameData = world.data
	var gov: Dictionary = data.find("governments", player.government)
	_append(out, gov.get("effects", []), "governments", player.government)
	for t: String in player.techs:
		var tech: Dictionary = data.find("techs", t)
		if tech.has("effects"):
			_append(out, tech["effects"], "techs", t)
	for c: String in player.civics:
		_append(out, data.find("civics", c).get("effects", []), "civics", c)
	for city: City in world.cities_of(player.id):
		for b: String in city.buildings:
			for e: Dictionary in data.find("buildings", b).get("effects", []):
				if str(e.get("scope", "city")) == "player":
					out.append(_tag(e, "buildings", b))
	out.append_array(Policies.effects(world, player))
	out.append_array(Religion.player_effects(world, player))
	out.append_array(Taxes.effects(world, player))
	out.append_array(StatePolicy.effects(world, player))
	var civ: Dictionary = data.find("civilizations", player.civ)
	if civ.has("ability"):
		_append(out, (civ["ability"] as Dictionary).get("effects", []), "civilizations", player.civ)
	_difficulty(world, player, out)
	for ce: Dictionary in Congress.effects(world):
		out.append(ce)
	return out


## Difficulty level (rules.difficulty): AI yield bonus, extra content citizens for humans.
static func _difficulty(world: World, player: Player, out: Array[Dictionary]) -> void:
	var lvl: Dictionary = world.difficulty()
	if lvl.is_empty() or player.barbarian:
		return
	var src: String = "difficulty:" + str(lvl.get("id", ""))
	if player.human:
		var hc: int = int(lvl.get("human_content", 0))
		if hc != 0:
			out.append({"kind": "content", "value": hc, "source": src})
		return
	var bonus: int = int(lvl.get("ai_bonus_pct", 100)) - 100
	if bonus != 0:
		for y: String in ["shields", "science", "gold", "culture"]:
			out.append({"kind": "yield_pct", "yield": y, "value": bonus, "source": src})


## Effects that apply to one city: player-level effects plus its buildings,
## districts and the follower and worship beliefs of its religion.
static func city_effects(world: World, city: City, base: Array[Dictionary] = []) -> Array[Dictionary]:
	var data: GameData = world.data
	var player: Player = world.player(city.owner)
	var out: Array[Dictionary] = []
	var is_capital: bool = city.has_building(world.palace_id())
	for e: Dictionary in (base if not base.is_empty() else player_effects(world, player)):
		if bool(e.get("capital_only", false)) and not is_capital:
			continue
		out.append(e)
	for b: String in city.buildings:
		for e: Dictionary in data.find("buildings", b).get("effects", []):
			if str(e.get("scope", "city")) != "player":
				out.append(_tag(e, "buildings", b))
	for c: Vector2i in city.districts:
		var did: String = city.districts[c]
		_append(out, data.find("districts", did).get("effects", []), "districts", did)
	if world.city_powered(city):
		for b2: String in city.buildings:
			_append(out, data.find("buildings", b2).get("effects_powered", []), "buildings", b2)
	if not city.religion.is_empty() and world.religions.has(city.religion):
		var rel: Dictionary = world.religions[city.religion]
		for b: String in rel.get("beliefs", []):
			var belief: Dictionary = data.find("beliefs", b)
			if belief.get("kind", "") in ["follower", "worship"]:
				_append(out, belief.get("effects", []), "beliefs", b)
	return out


static func _append(out: Array[Dictionary], effects: Array, source_type: String, source_id: String) -> void:
	for e: Dictionary in effects:
		out.append(_tag(e, source_type, source_id))


static func _tag(e: Dictionary, source_type: String, source_id: String) -> Dictionary:
	var d: Dictionary = e.duplicate()
	d["source_type"] = source_type
	d["source"] = source_id
	return d


## Sum of values of one kind. filter: extra fields that must match (e.g. {"yield": "science"}).
static func total(effects: Array[Dictionary], kind: String, filter: Dictionary = {}) -> int:
	var sum := 0
	for e: Dictionary in effects:
		if e.get("kind", "") != kind:
			continue
		var ok := true
		for k: String in filter:
			if e.has(k) and e[k] != filter[k]:
				ok = false
				break
		if ok:
			sum += int(e.get("value", 0))
	return sum


## The last value of a kind (for settings such as corruption_pct), or default.
static func value(effects: Array[Dictionary], kind: String, default: int) -> int:
	var v := default
	for e: Dictionary in effects:
		if e.get("kind", "") == kind:
			v = int(e.get("value", 0))
	return v


static func of_kind(effects: Array[Dictionary], kind: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in effects:
		if e.get("kind", "") == kind:
			out.append(e)
	return out
