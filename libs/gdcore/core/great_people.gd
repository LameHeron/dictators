class_name GreatPeople
extends RefCounted
## Great people (rules.great_people, assets/objects/great_people): each turn
## specialists and districts add points of their type (scientist, engineer,
## general, prophet, artist; generals also from won battles). When a type's
## points reach its cost, a named great person is born in the capital as a unit
## that acts once: a scientific breakthrough, rushed production, a great work,
## a religion founded or a city converted. Great generals stay and lead.

const TYPES: Array[String] = ["scientist", "engineer", "general", "prophet", "artist"]


static func _r(world: World, key: String, default: Variant) -> Variant:
	return world.data.rule("great_people." + key, default)


static func cost(world: World, pid: int, type: String) -> int:
	var n: int = int(world.player(pid).gp_count.get(type, 0))
	var base: float = float(_r(world, "base_cost", 100))
	return int(base * pow(1.0 + float(_r(world, "cost_growth_pct", 60)) / 100.0, float(n))) * world.speed_pct() / 100


## Points a player earns per turn, by type.
static func income(world: World, pid: int) -> Dictionary:
	var out: Dictionary = {}
	var sources: Dictionary = _r(world, "sources", {})
	var sp: int = int(_r(world, "specialist_points", 2))
	var dp: int = int(_r(world, "district_points", 1))
	for c: City in world.cities_of(pid):
		for t: String in sources:
			var src: Dictionary = sources[t]
			var n := 0
			if src.has("specialist"):
				n += int(c.specialists.get(str(src["specialist"]), 0)) * sp
			if src.has("district") and c.has_district(str(src["district"])):
				n += dp
			if n > 0:
				out[t] = int(out.get(t, 0)) + n
	return out


## Adds a turn of points and lets great people be born.
static func update(world: World, pid: int) -> void:
	var p: Player = world.player(pid)
	if p.barbarian or world.cities_of(pid).is_empty():
		return
	var inc: Dictionary = income(world, pid)
	var gp_pct: int = Modifiers.total(Modifiers.player_effects(world, p), "great_people_pct")
	if gp_pct != 0:
		for t0: String in inc:
			inc[t0] = maxi(0, int(inc[t0]) * (100 + gp_pct) / 100)
	for t: String in inc:
		p.gp_points[t] = int(p.gp_points.get(t, 0)) + int(inc[t])
	for t2: String in TYPES:
		var c: int = cost(world, pid, t2)
		if int(p.gp_points.get(t2, 0)) >= c:
			p.gp_points[t2] = int(p.gp_points[t2]) - c
			born(world, pid, t2)


static func add_points(world: World, pid: int, type: String, n: int) -> void:
	var p: Player = world.player(pid)
	if p == null or p.barbarian:
		return
	p.gp_points[type] = int(p.gp_points.get(type, 0)) + n


## The next unused great person of a type the player's era allows, or "".
static func next_person(world: World, pid: int, type: String) -> String:
	var era_i: int = world.era_index(world.player(pid).era)
	for gp: Dictionary in world.data.all("great_people"):
		if str(gp["type"]) != type or world.great_people_born.has(gp["id"]):
			continue
		if world.era_index(str(gp["era"])) <= era_i:
			return str(gp["id"])
	# None of the player's eras left: the earliest one still unborn.
	for gp2: Dictionary in world.data.all("great_people"):
		if str(gp2["type"]) == type and not world.great_people_born.has(gp2["id"]):
			return str(gp2["id"])
	return ""


static func born(world: World, pid: int, type: String) -> Unit:
	var p: Player = world.player(pid)
	var city: City = world.capital_of(pid)
	if city == null:
		var cs: Array[City] = world.cities_of(pid)
		if cs.is_empty():
			return null
		city = cs[0]
	var uid: String = str((_r(world, "units", {}) as Dictionary).get(type, ""))
	if uid.is_empty():
		return null
	var u: Unit = world.create_unit(uid, pid, city.cell)
	var who: String = next_person(world, pid, type)
	if not who.is_empty():
		u.title = who
		world.great_people_born[who] = pid
	p.gp_count[type] = int(p.gp_count.get(type, 0)) + 1
	world.record(pid, "hist_great_person", [world.civ_key(pid), "great_people:" + who if not who.is_empty() else "units:" + uid])
	world.message(pid, "msg_great_person", ["great_people:" + who if not who.is_empty() else "units:" + uid, city.name])
	world.event.emit("great_person", {"player": pid, "type": type, "unit": u.id, "who": who})
	return u


static func type_of(world: World, u: Unit) -> String:
	var units: Dictionary = _r(world, "units", {})
	for t: String in units:
		if str(units[t]) == u.type:
			return t
	return ""


## What a great person can do where it stands: an action key or "".
static func action(world: World, u: Unit) -> String:
	if u == null or u.moves_left <= 0:
		return ""
	var t: String = type_of(world, u)
	var c: City = world.city_at(u.cell)
	match t:
		"scientist":
			return "gp_breakthrough" if c != null and c.owner == u.owner and not world.player(u.owner).research.is_empty() else ""
		"engineer":
			return "gp_hurry" if c != null and c.owner == u.owner and not c.production.is_empty() else ""
		"artist":
			return "gp_great_work" if c != null and c.owner == u.owner else ""
		"prophet":
			if world.player(u.owner).religion.is_empty() and not world.free_beliefs("founder").is_empty() and not world.free_beliefs("follower").is_empty() and not world.cities_of(u.owner).is_empty():
				return "gp_found_religion"
			if c != null and not world.player(u.owner).religion.is_empty() and c.religion != world.player(u.owner).religion:
				return "gp_convert"
	return ""


## Era scale: later great people do more.
static func _scale(world: World, pid: int) -> float:
	return 1.0 + 0.5 * float(world.era_index(world.player(pid).era))


static func act(world: World, uid: int) -> bool:
	var u: Unit = world.unit(uid)
	var a: String = action(world, u)
	if a.is_empty():
		return false
	var p: Player = world.player(u.owner)
	var c: City = world.city_at(u.cell)
	match a:
		"gp_breakthrough":
			var cost_now: int = world.tech_cost(p.research, p.id)
			p.research_progress += maxi(int(_r(world, "science_min", 150)), cost_now * int(_r(world, "science_pct", 60)) / 100)
		"gp_hurry":
			var need: int = Economy.cost_of(world, str(c.production["kind"]), str(c.production["id"])) - c.shields
			c.shields += clampi(int(float(_r(world, "hurry_shields", 250)) * _scale(world, u.owner)), 0, maxi(0, need))
		"gp_great_work":
			var cul: int = int(float(_r(world, "work_culture", 150)) * _scale(world, u.owner))
			c.culture += cul
			p.civic_progress += cul
			c.support = mini(100, c.support + int(_r(world, "work_support", 15)))
			p.great_works += 1
		"gp_found_religion":
			p.faith = maxi(p.faith, world.data.rule_int("religion.found_cost", 40))
			var fb: Array[String] = world.free_beliefs("founder")
			var wb: Array[String] = world.free_beliefs("follower")
			if not world.found_religion(u.owner, fb[0], wb[0], true):
				return false
		"gp_convert":
			c.religion = p.religion
			c.pressure[p.religion] = world.data.rule_int("religion.convert_threshold", 20) * 3
	world.message(u.owner, "msg_gp_acted", ["great_people:" + u.title if not u.title.is_empty() else "units:" + u.type, "str:" + a])
	world.event.emit("great_person_acted", {"unit": uid, "action": a, "owner": u.owner})
	world.remove_unit(uid)
	world.changed.emit()
	return true


## Combat bonus from a great general on or next to the unit's tile.
static func general_pct(world: World, unit: Unit) -> int:
	var gu: String = str((_r(world, "units", {}) as Dictionary).get("general", "great_general"))
	for c: Vector2i in world.map.cells_in_radius(unit.cell, 1):
		for o: Unit in world.units_at(c):
			if o.owner == unit.owner and o.type == gu:
				return int(_r(world, "general_pct", 25))
	return 0
