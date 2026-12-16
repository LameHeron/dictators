class_name Volcanoes
extends RefCounted
## Volcanoes (rules.living_map.volcanoes). Each volcano has a character set in
## the map: freq (% chance of an eruption per turn) and power 1..3. Most
## eruptions are weak: smoke and a little ash that makes the land around more
## fertile. Strong ones rumble for a few turns first, then pour lava down the
## slope (it burns improvements and units and cools into a lava field that
## weathers into rich volcanic land), throw an ash cloud downwind (no flights,
## more fertile soil) and, at sea, raise new land or sink ships nearby.

const SEA: Array[String] = ["shallow_sea", "ocean", "deep_ocean"]


static func _r(world: World, key: String, default: Variant) -> Variant:
	return world.data.rule("living_map.volcanoes." + key, default)


## Gives every volcano tile a character if the map has none for it.
static func ensure(map: HexMap, data: GameData, seed_: int = 0) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_ if seed_ != 0 else map.width * 13 + map.height * 7 + 11
	var freq: Array = data.rule("living_map.volcanoes.freq", [1, 4])
	var power: Array = data.rule("living_map.volcanoes.power", [1, 3])
	for i: int in map.size():
		if map.terrain[i] == "volcano" and not map.volcanoes.has(map.cell_of(i)):
			map.volcanoes[map.cell_of(i)] = {"freq": snappedf(rng.randf_range(float(freq[0]), float(freq[1])), 0.1),
				"power": rng.randi_range(int(power[0]), int(power[1]))}


## Places underwater volcanoes on a new map (generator).
static func place_underwater(map: HexMap, data: GameData, rng: RandomNumberGenerator) -> void:
	var sea: Array[Vector2i] = []
	for i: int in map.size():
		if map.terrain[i] in SEA:
			sea.append(map.cell_of(i))
	var want: int = sea.size() * int(data.rule("living_map.volcanoes.per_1000_sea", 3)) / 1000
	var freq: Array = data.rule("living_map.volcanoes.freq", [1, 4])
	for k: int in want:
		if sea.is_empty():
			break
		var c: Vector2i = sea[rng.randi_range(0, sea.size() - 1)]
		map.volcanoes[c] = {"freq": snappedf(rng.randf_range(float(freq[0]), float(freq[1])) * 0.6, 0.1), "power": rng.randi_range(1, 3)}


static func is_underwater(world: World, cell: Vector2i) -> bool:
	return world.map.volcanoes.has(cell) and not world.is_land(cell)


static func update_all(world: World) -> void:
	for cell: Vector2i in world.ash.keys():
		var left: int = int(world.ash[cell]) - 1
		if left <= 0:
			world.ash.erase(cell)
			world.map.touch(cell)
		else:
			world.ash[cell] = left
	for cell2: Vector2i in world.map.volcanoes.keys():
		var v: Dictionary = world.map.volcanoes[cell2]
		if world.rumble.has(cell2):
			var left2: int = int(world.rumble[cell2]) - 1
			if left2 <= 0:
				world.rumble.erase(cell2)
				erupt(world, cell2, true)
			else:
				world.rumble[cell2] = left2
			continue
		if world.rng.randf() * 100.0 >= float(v.get("freq", 2.0)):
			continue
		var strong_pct: float = 100.0 - float(_r(world, "weak_pct", 75)) + float(_r(world, "strong_bonus_per_power", 10)) * float(int(v.get("power", 1)) - 1)
		if world.rng.randf() * 100.0 < strong_pct:
			world.rumble[cell2] = int(_r(world, "warn_turns", 2))
			world.map.touch(cell2)
			_notify(world, cell2, "msg_volcano_rumble", true)
			world.event.emit("volcano", {"cell": cell2, "kind": "rumble"})
		else:
			erupt(world, cell2, false)


## Players who should hear about a volcano: owners of land near it.
static func _notify(world: World, cell: Vector2i, key: String, needs_tech: bool) -> void:
	var tech: String = str(_r(world, "warn_tech", "seismology"))
	var told: Dictionary = {}
	for c: Vector2i in world.map.cells_in_radius(cell, 3):
		var own: int = world.owner_at(c)
		if own < 0 or told.has(own):
			continue
		told[own] = true
		if needs_tech and not world.player(own).knows(tech):
			continue
		world.message(own, key, [int(_r(world, "warn_turns", 2))] if key == "msg_volcano_rumble" else [])


static func erupt(world: World, cell: Vector2i, strong: bool) -> void:
	var map: HexMap = world.map
	var v: Dictionary = map.volcanoes.get(cell, {"power": 1})
	var power: int = int(v.get("power", 1))
	var gain: float = float(world.data.rule("living_map.fertility.ash_gain", 12))
	if not strong:
		for c: Vector2i in map.cells_in_radius(cell, 1):
			_fertilize(world, c, gain * 0.3)
		world.event.emit("volcano", {"cell": cell, "kind": "weak"})
		return
	var lava: Array[Vector2i] = []
	if world.is_land(cell):
		lava = _lava_flow(world, cell, power)
	else:
		_sea_eruption(world, cell, power)
	_ash_cloud(world, cell, power, gain)
	_notify(world, cell, "msg_volcano_erupted", false)
	world.event.emit("volcano", {"cell": cell, "kind": "strong", "lava": lava})


static func _fertilize(world: World, c: Vector2i, amount: float) -> void:
	var map: HexMap = world.map
	if not map.in_bounds(c) or not map.has_soils() or map.soil[map.index_of(c)].is_empty():
		return
	var i: int = map.index_of(c)
	map.fertility[i] = clampf(map.fertility[i] + amount, 0.0, 100.0)


## Lava runs down from the crater over 1..4 tiles (more for strong volcanoes),
## picking the lowest neighbor. A city on the way loses citizens but stays;
## lava that reaches the sea makes new land.
static func _lava_flow(world: World, cell: Vector2i, power: int) -> Array[Vector2i]:
	var map: HexMap = world.map
	var span: Array = _r(world, "lava_cells", [1, 4])
	var n: int = clampi(world.rng.randi_range(int(span[0]), int(span[1])) + power - 2, int(span[0]), int(span[1]))
	var out: Array[Vector2i] = []
	var cur: Vector2i = cell
	var seen: Dictionary = {cell: true}
	for k: int in n:
		var cands: Array[Vector2i] = []
		var best_e := 99
		for nb: Vector2i in map.neighbors(cur):
			var w: Vector2i = map.wrap_cell(nb)
			if not map.in_bounds(w) or seen.has(w) or map.terrain_at(w) in ["volcano", "lava"]:
				continue
			var e: int = GameData.int_of(world.data.find("terrain", map.terrain_at(w)), "elevation")
			if e < best_e:
				best_e = e
				cands = [w]
			elif e == best_e:
				cands.append(w)
		if cands.is_empty():
			break
		var nxt: Vector2i = cands[world.rng.randi_range(0, cands.size() - 1)]
		seen[nxt] = true
		var city: City = world.city_at(nxt)
		if city != null:
			city.size = maxi(1, city.size - int(_r(world, "city_loss", 1)))
			world.message(city.owner, "msg_lava_city", [city.name])
			break
		if not world.is_land(nxt):
			if map.terrain_at(nxt) in ["shallow_sea", "ocean", "lake"]:
				_new_land(world, nxt)
				out.append(nxt)
			break
		_cover_with_lava(world, nxt)
		out.append(nxt)
		cur = nxt
	return out


static func _cover_with_lava(world: World, c: Vector2i) -> void:
	var map: HexMap = world.map
	for u: Unit in world.units_at(c):
		world.remove_unit(u.id)
	for layer: String in map.improvements_at(c).keys():
		map.set_improvement(c, layer, "")
	if map.has_river(c):
		map.remove_river(c)
	if world.district_id_at(c).is_empty():
		LivingMap.change_terrain(world, c, "lava")
		world.timers[c] = [world.turn + int(_r(world, "lava_turns", 5)), "lava", ""]
	world.pressure.erase(c)


## Lava meeting water hardens at once into a new lava field.
static func _new_land(world: World, c: Vector2i) -> void:
	var map: HexMap = world.map
	for u: Unit in world.units_at(c):
		world.remove_unit(u.id)
	LivingMap.change_terrain(world, c, "basalt")
	world.timers[c] = [world.turn + int(_r(world, "field_turns", 40)), "field", ""]
	if map.has_soils():
		var i: int = map.index_of(c)
		map.soil[i] = "volcanic"
		map.fertility[i] = 60.0
	if map.has_climate():
		map.humidity[map.index_of(c)] = 60.0
	world.message(-1, "msg_new_land", [])


## An underwater eruption: ships around may sink; in shallow water a new
## volcanic island rises, deeper water gets shallower.
static func _sea_eruption(world: World, cell: Vector2i, power: int) -> void:
	var map: HexMap = world.map
	var loss: float = float(_r(world, "ship_loss_pct", 30))
	for c: Vector2i in map.cells_in_radius(cell, 1):
		for u: Unit in world.units_at(c):
			if world.domain_of(u) == "sea" and world.rng.randf() * 100.0 < loss:
				for cargo: Unit in world.cargo_of(u):
					world.remove_unit(cargo.id)
				world.message(u.owner, "msg_ship_lost_volcano", ["units:" + u.type])
				world.remove_unit(u.id)
	var tid: String = map.terrain_at(cell)
	if tid == "shallow_sea":
		if world.rng.randf() * 100.0 < float(_r(world, "island_pct", 50)) + 10.0 * float(power - 1):
			for u2: Unit in world.units_at(cell):
				world.remove_unit(u2.id)
			LivingMap.change_terrain(world, cell, "volcano")
			if map.has_soils():
				map.soil[map.index_of(cell)] = "volcanic"
				map.fertility[map.index_of(cell)] = 50.0
			world.message(-1, "msg_new_island", [])
	elif tid == "deep_ocean":
		LivingMap.change_terrain(world, cell, "ocean")
	elif tid == "ocean":
		LivingMap.change_terrain(world, cell, "shallow_sea")


## Ash drifts downwind: east in the mid latitudes, west in the tropics.
static func _ash_cloud(world: World, cell: Vector2i, power: int, gain: float) -> void:
	var map: HexMap = world.map
	var dx: int = -1 if Climate.latitude(map, cell) < 0.33 else 1
	var radius: int = int(_r(world, "ash_radius", 2)) + power
	var turns: int = int(_r(world, "ash_turns", 3)) + power
	var core: Array[Vector2i] = []
	for r: int in radius + 1:
		core.append(map.wrap_cell(Vector2i(cell.x + dx * r, cell.y)))
	var cloud: Dictionary = {}
	for c: Vector2i in core:
		for c2: Vector2i in map.cells_in_radius(c, 1):
			if map.in_bounds(c2):
				cloud[c2] = true
	for c3: Vector2i in cloud:
		world.ash[c3] = maxi(int(world.ash.get(c3, 0)), turns)
		_fertilize(world, c3, gain)
		map.touch(c3)


## Forecast text data for a volcano: [state, turns] where state is
## "rumble" (strong eruption due) or "" when quiet.
static func forecast(world: World, cell: Vector2i) -> Array:
	if world.rumble.has(cell):
		return ["rumble", int(world.rumble[cell])]
	return ["", 0]
