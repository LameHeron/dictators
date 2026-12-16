class_name Deposits
extends RefCounted
## Hidden, finite resource deposits. Every resource on the map is a deposit with a
## depth (0 surface: anyone sees it; 1 shallow: found by workers; 2 deep: found by
## geologists) and an amount (turns of extraction; -1 = renewable). Both are rolled
## at the start of a game inside the bounds of the resource's info.yaml "deposit",
## shifted by the terrain's "deposits" rules and the game settings, and always
## clamped back into the resource's min/max. Each player discovers deposits on its
## own; extracting may need technologies (per depth, and per terrain).


## Rolls depth and amount for every resource that has none yet (scenario maps may
## set them explicitly).
static func roll_all(world: World) -> void:
	var map: HexMap = world.map
	var data: GameData = world.data
	var abundance: int = int((data.rule("resources.abundance", {}) as Dictionary).get(str(world.settings.get("abundance", "normal")), 100))
	var conceal: Array = (data.rule("resources.concealment", {}) as Dictionary).get(str(world.settings.get("concealment", "normal")), [100, 100, 100])
	var rng := RandomNumberGenerator.new()
	rng.seed = world.game_seed * 7 + 13
	for cell: Vector2i in map.resources:
		if map.deposits.has(cell):
			continue
		map.deposits[cell] = roll(data, str(map.resources[cell]), map.terrain_at(cell), abundance, conceal, rng)


static func roll(data: GameData, rid: String, terrain_id: String, abundance_pct: int, conceal: Array, rng: RandomNumberGenerator) -> Dictionary:
	var dep: Dictionary = data.find("resources", rid).get("deposit", {})
	var tdep: Dictionary = data.find("terrain", terrain_id).get("deposits", {})
	var dmin: int = int((dep.get("depth", {}) as Dictionary).get("min", 0))
	var dmax: int = int((dep.get("depth", {}) as Dictionary).get("max", 0))
	var weights: Array = dep.get("depth_weights", [])
	var total := 0.0
	var w: Array[float] = []
	for d: int in range(dmax + 1):
		var base: float = float(weights[d]) if d < weights.size() else 1.0
		if d < dmin:
			base = 0.0
		var k: float = float(conceal[d]) / 100.0 if d < conceal.size() else 1.0
		w.append(base * k)
		total += base * k
	var depth: int = dmin
	if total > 0.0:
		var pick: float = rng.randf() * total
		for d2: int in w.size():
			pick -= w[d2]
			if pick <= 0.0:
				depth = d2
				break
	depth = clampi(depth + int(tdep.get("depth_shift", 0)), dmin, dmax)
	var amount: int = -1
	if not bool(dep.get("renewable", true)):
		var amin: int = int((dep.get("amount", {}) as Dictionary).get("min", 1))
		var amax: int = int((dep.get("amount", {}) as Dictionary).get("max", amin))
		amount = rng.randi_range(amin, amax)
		amount = amount * abundance_pct / 100 * int(tdep.get("amount_pct", 100)) / 100
		amount = clampi(amount, amin, amax)
	return {"depth": depth, "amount": amount}


static func depth_of(world: World, cell: Vector2i) -> int:
	return int((world.map.deposits.get(world.map.wrap_cell(cell), {}) as Dictionary).get("depth", 0))


static func amount_of(world: World, cell: Vector2i) -> int:
	return int((world.map.deposits.get(world.map.wrap_cell(cell), {}) as Dictionary).get("amount", -1))


static func is_discovered(world: World, pid: int, cell: Vector2i) -> bool:
	if pid < 0:
		return true
	return world.player(pid).discovered.has(world.map.wrap_cell(cell))


## The resource a player knows on a cell, or "".
static func visible_resource(world: World, pid: int, cell: Vector2i) -> String:
	var rid: String = world.map.resource_at(cell)
	if rid.is_empty() or not is_discovered(world, pid, cell):
		return ""
	return rid


## Technologies still missing to extract a deposit (resource, depth, terrain).
static func missing_techs(world: World, pid: int, cell: Vector2i) -> Array[String]:
	var out: Array[String] = []
	var rid: String = world.map.resource_at(cell)
	if rid.is_empty():
		return out
	var p: Player = world.player(pid)
	var res: Dictionary = world.data.find("resources", rid)
	var needed: Array[String] = []
	var req: String = str(res.get("requires_tech", ""))
	if not req.is_empty():
		needed.append(req)
	var by_depth: Dictionary = (res.get("deposit", {}) as Dictionary).get("extract_tech", {})
	var t2: String = str(by_depth.get(str(depth_of(world, cell)), ""))
	if not t2.is_empty():
		needed.append(t2)
	var t3: String = str((world.data.find("terrain", world.map.terrain_at(cell)).get("deposits", {}) as Dictionary).get("extract_tech", ""))
	if not t3.is_empty():
		needed.append(t3)
	for t: String in needed:
		if p != null and not p.knows(t) and not out.has(t):
			out.append(t)
	return out


## Depth from which a resource needs a deep quarry (0 = never).
static func quarry_depth(world: World, rid: String) -> int:
	return int((world.data.find("resources", rid).get("deposit", {}) as Dictionary).get("needs_quarry", 0))


## True when the deposit on a cell lies too deep to extract without a deep quarry.
static func needs_quarry(world: World, cell: Vector2i) -> bool:
	var rid: String = world.map.resource_at(cell)
	if rid.is_empty():
		return false
	var qd: int = quarry_depth(world, rid)
	return qd > 0 and depth_of(world, cell) >= qd


## True when the land improvement on a cell extracts deep deposits.
static func has_quarry(world: World, cell: Vector2i) -> bool:
	var imp: String = world.map.improvement_at(cell, "land")
	return not imp.is_empty() and bool(world.data.find("improvements", imp).get("deep_extraction", false))


## A deep quarry may go here: the player knows a deep deposit that needs one.
static func quarry_site(world: World, pid: int, cell: Vector2i) -> bool:
	return needs_quarry(world, cell) and is_discovered(world, pid, cell) and amount_of(world, cell) != 0


## True when the player gets the resource's bonus from this cell.
static func yields_bonus(world: World, pid: int, cell: Vector2i) -> bool:
	if world.map.resource_at(cell).is_empty() or amount_of(world, cell) == 0:
		return false
	if needs_quarry(world, cell) and not has_quarry(world, cell):
		return false
	if pid < 0:
		return true
	return is_discovered(world, pid, cell) and missing_techs(world, pid, cell).is_empty()


## Marks surface deposits as discovered on newly visible cells.
static func discover_visible(world: World, pid: int, cells: PackedInt32Array) -> void:
	var p: Player = world.player(pid)
	for idx: int in cells:
		var c: Vector2i = world.map.cell_of(idx)
		if world.map.resources.has(c) and not p.discovered.has(c) and depth_of(world, c) == 0:
			p.discovered[c] = true



## Survey with a unit: reveals deposits down to the unit's survey depth within its
## radius and ends its turn. Returns the newly found cells.
static func survey(world: World, u: Unit) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	var sv: Dictionary = world.unit_def(u).get("survey", {})
	if sv.is_empty() or u.moves_left <= 0:
		return found
	var depth: int = int(sv.get("depth", 1))
	var p: Player = world.player(u.owner)
	for c: Vector2i in world.map.cells_in_radius(u.cell, int(sv.get("radius", 1))):
		p.surveyed[c] = maxi(int(p.surveyed.get(c, -1)), depth)
		if world.map.resources.has(c) and not p.discovered.has(c) and depth_of(world, c) <= depth:
			p.discovered[c] = true
			found.append(c)
	u.moves_left = 0
	u.done = true
	return found


## Uses up deposits on tiles worked by a city (only when the owner extracts them).
## Returns the ids of resources that ran out.
static func deplete(world: World, c: City) -> Array[String]:
	var gone: Array[String] = []
	var per_turn: int = world.data.rule_int("resources.depletion_per_turn", 1)
	var tiles: Array[Vector2i] = [c.cell]
	tiles.append_array(c.worked)
	for cell: Vector2i in tiles:
		var amount: int = amount_of(world, cell)
		if amount < 0 or not yields_bonus(world, c.owner, cell):
			continue
		amount -= per_turn
		if amount <= 0:
			gone.append(world.map.resource_at(cell))
			world.map.set_resource(cell, "")
			world.map.deposits.erase(world.map.wrap_cell(cell))
		else:
			(world.map.deposits[world.map.wrap_cell(cell)] as Dictionary)["amount"] = amount
	return gone
