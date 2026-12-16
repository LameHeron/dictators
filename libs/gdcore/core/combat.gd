class_name Combat
extends RefCounted
## Civ 1 style combat: one roll, the attacker wins with probability A / (A + D).
## Strengths include veteran status, terrain, river, fortification, city walls and
## unit_strength_pct effects. A defender losing outside a city takes its whole stack.


static func attack_strength(world: World, unit: Unit) -> float:
	var ud: Dictionary = world.unit_def(unit)
	var s: float = float(GameData.int_of(ud, "attack"))
	var pct: int = 0
	if unit.veteran:
		pct += world.data.rule_int("combat.veteran_bonus_pct", 50)
	pct += _strength_pct(world, unit, "attack")
	# Storming a shore from a ship: half strength, except marines.
	if unit.transport >= 0 and world.domain_of(unit) == "land" and not world.has_ability(unit, "amphibious"):
		pct -= 50
	return s * (100.0 + pct) / 100.0


static func defense_strength(world: World, unit: Unit, attacker: Unit = null) -> float:
	var ud: Dictionary = world.unit_def(unit)
	var s: float = float(GameData.int_of(ud, "defense"))
	var cell: Vector2i = unit.cell
	var pct: int = 0
	var terrain: Dictionary = world.data.find("terrain", world.map.terrain_at(cell))
	if ud.get("domain", "land") == "land":
		pct += GameData.int_of(terrain, "defense")
		if world.map.has_river(cell):
			pct += world.data.rule_int("movement.river_defense_pct", 25)
	if unit.veteran:
		pct += world.data.rule_int("combat.veteran_bonus_pct", 50)
	var city: City = world.city_at(cell)
	if unit.fortified or city != null:
		pct += world.data.rule_int("combat.fortified_bonus_pct", 50)
	if city != null:
		pct += world.data.rule_int("combat.city_defense_bonus_pct", 0)
		if attacker == null or world.unit_def(attacker).get("domain", "land") == "land":
			pct += Modifiers.total(Modifiers.city_effects(world, city), "city_defense_pct")
	if ud.get("domain", "land") == "land":
		pct += WatchPosts.defense_pct(world, cell)
	pct += _strength_pct(world, unit, "defense")
	if attacker != null and world.domain_of(attacker) == "air" and world.has_ability(unit, "anti_air"):
		pct += 100
	return s * (100.0 + pct) / 100.0


static func _has_flying(world: World, cell: Vector2i) -> bool:
	for u: Unit in world.units_at(cell):
		if world.domain_of(u) == "air":
			return true
	return false


static func _strength_pct(world: World, unit: Unit, stat: String) -> int:
	var domain: String = str(world.unit_def(unit).get("domain", "land"))
	var sum := GreatPeople.general_pct(world, unit) if domain == "land" else 0
	for e: Dictionary in Modifiers.of_kind(Modifiers.player_effects(world, world.player(unit.owner)), "unit_strength_pct"):
		if e.get("stat", stat) != stat:
			continue
		if e.has("domain") and e["domain"] != domain:
			continue
		sum += int(e["value"])
	return sum


## The unit that defends a cell against the attacker: the strongest defender.
static func best_defender(world: World, cell: Vector2i, attacker: Unit = null) -> Unit:
	var best: Unit = null
	var best_s: float = -1.0
	var air_only: bool = attacker != null and world.domain_of(attacker) == "air" and world.has_ability(attacker, "intercept")
	for u: Unit in world.units_at(cell):
		if u.transport >= 0:
			continue
		# Aircraft in flight can only be attacked by interceptors.
		var flying: bool = world.domain_of(u) == "air" and world.city_at(cell) == null
		if attacker != null and flying and not world.has_ability(attacker, "intercept"):
			continue
		if air_only and not flying and world.city_at(cell) == null and _has_flying(world, cell):
			continue
		var s: float = defense_strength(world, u, attacker)
		if s > best_s:
			best_s = s
			best = u
	return best


## Chance that the attacker wins, 0..1.
static func win_chance(world: World, attacker: Unit, cell: Vector2i) -> float:
	if world.can_capture_at(attacker, cell):
		return 1.0   # unguarded workers and settlers are taken without a fight
	var defender: Unit = best_defender(world, cell, attacker)
	if defender == null:
		return 1.0
	var a: float = attack_strength(world, attacker)
	var d: float = defense_strength(world, defender, attacker)
	if a + d <= 0.0:
		return 0.0
	return a / (a + d)


## Resolves an attack. Returns { winner: "attacker" | "defender", attacker, defender, killed: [ids] }.
static func resolve(world: World, attacker: Unit, cell: Vector2i) -> Dictionary:
	var defender: Unit = best_defender(world, cell, attacker)
	if defender == null:
		return {}
	var chance: float = win_chance(world, attacker, cell)
	var attacker_wins: bool = world.rng.randf() < chance
	var killed: Array[int] = []
	var result: Dictionary = {
		"attacker": attacker.id, "attacker_type": attacker.type, "attacker_owner": attacker.owner,
		"defender": defender.id, "defender_type": defender.type, "defender_owner": defender.owner,
		"cell": cell, "chance": chance,
	}
	var vet_chance: int = world.data.rule_int("combat.veteran_chance_pct", 50)
	if attacker_wins:
		result["winner"] = "attacker"
		var in_city: bool = world.city_at(cell) != null
		if in_city or not bool(world.data.rule("combat.kill_stack_outside_city", true)):
			killed.append(defender.id)
		else:
			for u: Unit in world.units_at(cell):
				killed.append(u.id)
		if not attacker.veteran and world.rng.randi_range(1, 100) <= vet_chance:
			attacker.veteran = true
	else:
		result["winner"] = "defender"
		killed.append(attacker.id)
		if not defender.veteran and world.rng.randi_range(1, 100) <= vet_chance:
			defender.veteran = true
	result["killed"] = killed
	return result
