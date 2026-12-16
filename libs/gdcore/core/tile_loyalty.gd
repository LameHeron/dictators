class_name TileLoyalty
extends RefCounted
## Loyalty of single populated tiles, 0..100. A tile where enough people live
## (worked tiles, more with a farm or mine; districts with their specialists)
## weighs its own country's culture and religion against foreign influence
## reaching it, leans on its city's state support and on its neighbors, and
## moves a few points toward that each round. During a war a disloyal tile on
## the border can go over to the enemy it is loyal to. All numbers come from
## rules.tile_loyalty.


static func r(world: World, key: String, default: float) -> float:
	return float(world.data.rule("tile_loyalty." + key, default))


## People living on a tile of the city that holds it (0 for the city center,
## which follows the city's own support).
static func population(world: World, cell: Vector2i) -> int:
	var c: City = city_of(world, cell)
	if c == null or c.cell == cell:
		return 0
	var did: String = str(c.districts.get(cell, ""))
	if not did.is_empty():
		var n: int = int(r(world, "district_population", 2))
		var slots: Dictionary = world.data.find("districts", did).get("specialists", {})
		for sid: String in slots:
			n += mini(int(c.specialists.get(sid, 0)), int(slots[sid]))
		return n
	if not c.worked.has(cell):
		return 0
	var n2: int = int(r(world, "worked_population", 1))
	if not world.map.improvement_at(cell, "land").is_empty():
		n2 += int(r(world, "improved_population", 1))
	return n2


static func city_of(world: World, cell: Vector2i) -> City:
	var cid: int = world.tile_city_id(cell)
	return world.city(cid) if cid >= 0 else null


static func is_populated(world: World, cell: Vector2i) -> bool:
	return population(world, cell) >= int(r(world, "min_population", 2))


## Own and foreign influence on a tile: {"own", "foreign": {pid: value}, "pull"}.
static func influence(world: World, cell: Vector2i, owner: int, reports: Dictionary) -> Dictionary:
	var radius: int = int(Support.r(world, "radius", 8))
	var w_cult: float = Support.r(world, "culture_weight", 1.0)
	var w_rel: float = Support.r(world, "religion_weight", 4.0)
	var war_mult: float = Support.r(world, "war_multiplier", 1.5)
	var p: Player = world.player(owner)
	var state_rel: String = Support.state_religion(world, owner)
	var own := 0.0
	var foreign: Dictionary = {}
	for cid: int in world.cities:
		var s: City = world.cities[cid]
		var d: int = world.map.distance(s.cell, cell)
		if d > radius:
			continue
		var emit: float = Support.emission_factor(world, reports.get(cid, {}), s) * (1.0 - float(d) / float(radius + 1))
		var culture: float = maxf(0.0, float(int(((reports.get(cid, {}) as Dictionary).get("totals", {}) as Dictionary).get("culture", 0)))) * w_cult * emit
		if s.owner == owner:
			own += culture
		else:
			foreign[s.owner] = float(foreign.get(s.owner, 0.0)) + culture * (war_mult if p.is_at_war(s.owner) else 1.0)
		if not s.religion.is_empty():
			if s.religion == state_rel:
				own += w_rel * emit
			else:
				var founder: int = int((world.religions.get(s.religion, {}) as Dictionary).get("founder", s.owner))
				if founder != owner:
					foreign[founder] = float(foreign.get(founder, 0.0)) + w_rel * emit * (war_mult if p.is_at_war(founder) else 1.0)
	var pull := -1
	var best := 0.0
	var total := 0.0
	for pid: int in foreign:
		total += float(foreign[pid])
		if float(foreign[pid]) > best:
			best = float(foreign[pid])
			pull = pid
	return {"own": own, "foreign": foreign, "foreign_total": total, "pull": pull}


## Target loyalty of a tile: its share of influence mixed with its city's
## support, then pulled toward the loyalty of populated neighbors.
static func target(world: World, cell: Vector2i, reports: Dictionary) -> Dictionary:
	var owner: int = world.owner_at(cell)
	var c: City = city_of(world, cell)
	var inf: Dictionary = influence(world, cell, owner, reports)
	var share: float = 100.0 * float(inf["own"]) / (float(inf["own"]) + float(inf["foreign_total"]) + 1.0)
	var cw: float = r(world, "city_weight", 0.25)
	var t: float = cw * float(c.support if c != null else 50) + (1.0 - cw) * share
	var sum := 0.0
	var n := 0
	for nb: Vector2i in world.map.neighbors(cell):
		if world.owner_at(nb) == owner and world.tile_loyalty.has(nb):
			sum += float(world.tile_loyalty[nb])
			n += 1
	if n > 0:
		var nw: float = r(world, "neighbor_weight", 0.25)
		t = (1.0 - nw) * t + nw * sum / float(n)
	inf["target"] = clampi(int(roundf(t)), 0, 100)
	inf["share"] = share
	return inf


## Chance in percent that a tile goes over to the enemy it is loyal to this
## round, 0 when it cannot: it must be populated, not a district, below the
## threshold, its owner at war with that enemy, and the enemy's land next to it.
static func flip_chance(world: World, cell: Vector2i) -> float:
	var owner: int = world.owner_at(cell)
	var pull: int = int(world.tile_pull.get(cell, -1))
	if owner < 0 or pull < 0 or not world.tile_loyalty.has(cell):
		return 0.0
	if world.city_at(cell) != null or not world.district_id_at(cell).is_empty():
		return 0.0
	if not world.player(owner).is_at_war(pull) or not world.player(pull).alive:
		return 0.0
	var below: int = int(r(world, "flip_below", 40))
	var loyalty: int = int(world.tile_loyalty[cell])
	if loyalty >= below or not is_populated(world, cell):
		return 0.0
	var touches := false
	for nb: Vector2i in world.map.neighbors(cell):
		if world.owner_at(nb) == pull:
			touches = true
			break
	if not touches:
		return 0.0
	var pct: float = minf(r(world, "flip_max_pct", 6.0), float(below - loyalty) * r(world, "flip_pct_per_point", 0.2))
	if _guarded(world, cell, owner):
		pct /= r(world, "garrison_divisor", 3.0)
	return pct


## An own military unit on the tile or next to it.
static func _guarded(world: World, cell: Vector2i, owner: int) -> bool:
	var around: Array[Vector2i] = world.map.neighbors(cell)
	around.append(cell)
	for c2: Vector2i in around:
		for u: Unit in world.units_at(c2):
			if u.owner == owner and world.is_military(u):
				return true
	return false


## Updates every populated tile and returns the tiles that go over this round
## as [cell, new owner] pairs.
static func update_all(world: World, reports: Dictionary) -> Array:
	var step: int = int(r(world, "step", 10))
	var seen: Dictionary = {}
	for cid: int in world.cities:
		var c: City = world.cities[cid]
		var cells: Array[Vector2i] = []
		cells.assign(c.worked)
		for dc: Vector2i in c.districts:
			if dc != c.cell:
				cells.append(dc)
		for cell: Vector2i in cells:
			if not is_populated(world, cell) or world.owner_at(cell) != c.owner:
				continue
			seen[cell] = true
			var t: Dictionary = target(world, cell, reports)
			var cur: int = int(world.tile_loyalty.get(cell, c.support))
			world.tile_loyalty[cell] = clampi(cur + clampi(int(t["target"]) - cur, -step, step), 0, 100)
			world.tile_pull[cell] = int(t["pull"])
	for cell2: Vector2i in world.tile_loyalty.keys():
		if not seen.has(cell2):
			world.tile_loyalty.erase(cell2)
			world.tile_pull.erase(cell2)
	var flips: Array = []
	for cell3: Vector2i in seen:
		var pct: float = flip_chance(world, cell3)
		if pct > 0.0 and world.rng.randf() * 100.0 < pct:
			flips.append([cell3, int(world.tile_pull[cell3])])
	return flips
