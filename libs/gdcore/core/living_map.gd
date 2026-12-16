class_name LivingMap
extends RefCounted
## The living map (rules.living_map): soils and fertility, terrain that drifts
## with its climate, local heat from people, forests that cool and moisten the
## land around them, forest fires, terraforming by workers and delayed changes
## (lava cooling, saplings growing, old river beds drying). Volcanoes live in
## Volcanoes. Everything runs once a round from World._end_round().
##
## Climate a tile "feels" = base climate of the map (HexMap.temperature /
## humidity) + local offsets refreshed every round (world.local_temp /
## local_hum: people's heat and forests) + global warming (world.warming).
## Terrain drift looks at that climate without the tile's own microclimate, so
## a forest does not push itself out of its envelope.

const WILD_FORESTS: Array[String] = ["forest", "jungle", "taiga"]
const LIVING_VERSION: int = 1


static var _cache: Dictionary = {}
static var _cache_data: GameData = null


## A living_map rule, cached (rules only change on data reload).
static func _r(world: World, path: String, default: Variant) -> Variant:
	if _cache_data != world.data:
		_cache.clear()
		_cache_data = world.data
	if not _cache.has(path):
		_cache[path] = world.data.rule("living_map." + path, default)
	return _cache[path]


static func _rf(world: World, path: String, default: float) -> float:
	return float(_r(world, path, default))


# ---------------------------------------------------------------- setup

## Soils and fertility for a map that has none: the terrain's usual soil,
## adjusted by climate, volcanic land around volcanoes.
static func derive_soils(map: HexMap, data: GameData, seed_: int = 0) -> void:
	var n: int = map.size()
	map.soil.resize(n)
	map.fertility.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_ if seed_ != 0 else map.width * 31 + map.height * 17 + 5
	var spread: float = float(data.rule("living_map.fertility.start_spread", 10))
	var near_volcano: Dictionary = {}
	for i0: int in n:
		if map.terrain[i0] == "volcano":
			for c0: Vector2i in map.cells_in_radius(map.cell_of(i0), 2):
				near_volcano[c0] = true
	for i: int in n:
		var tid: String = map.terrain[i]
		var td: Dictionary = data.find("terrain", tid)
		if td.get("domain", "land") != "land":
			map.soil[i] = ""
			map.fertility[i] = 0.0
			continue
		var t: float = map.temperature[i] if map.has_climate() else 15.0
		var h: float = map.humidity[i] if map.has_climate() else 50.0
		var s: String = str(td.get("soil", "loam"))
		if tid in ["grassland", "plains", "steppe"]:
			if h < 25.0:
				s = "sand"
			elif t >= 0.0 and t <= 18.0 and h >= 30.0 and h <= 75.0:
				s = "chernozem"
			else:
				s = "loam"
		elif tid in ["tundra", "taiga"]:
			s = "permafrost" if t < -4.0 else "loam"
		var cell: Vector2i = map.cell_of(i)
		if near_volcano.has(cell) and not tid in ["mountains", "snow_mountains"] and rng.randf() < 0.6:
			s = "volcanic"
		map.soil[i] = s
		var base: float = float(GameData.int_of(data.find("soils", s), "fertility", 50))
		map.fertility[i] = clampf(base + (h - 50.0) * 0.1 + rng.randf_range(-spread, spread), 0.0, 100.0)


## Fills everything a living map needs on a map or save that lacks it.
static func ensure(world: World) -> void:
	var map: HexMap = world.map
	if not map.has_soils():
		derive_soils(map, world.data)
	Volcanoes.ensure(map, world.data)
	refresh(world)
	if world.living_version < LIVING_VERSION:
		calibrate(world)
		world.living_version = LIVING_VERSION
		refresh(world)


## Keeps the base climate of each tile inside its terrain's envelope with an
## inner margin once local offsets are added, so a fresh map is at rest: no
## drift and no droughts until something changes.
static func calibrate(world: World) -> void:
	var map: HexMap = world.map
	var inner_t: float = _rf(world, "forests.drought_heat", 2.0) + 0.5
	var inner_h: float = _rf(world, "forests.drought_humidity", 6.0) + 1.0
	for i: int in map.size():
		var env: Dictionary = world.data.find("terrain", map.terrain[i]).get("climate", {})
		if env.is_empty():
			continue
		var off_t: float = world.local_temp[i] - world.own_temp[i]
		var off_h: float = world.local_hum[i] - world.own_hum[i]
		var tr: Array = env.get("temp", [])
		if tr.size() == 2:
			map.temperature[i] = _fit(map.temperature[i] + off_t, float(tr[0]), float(tr[1]), inner_t) - off_t
		var hr: Array = env.get("humidity", [])
		if hr.size() == 2:
			map.humidity[i] = clampf(_fit(map.humidity[i] + off_h, float(hr[0]), float(hr[1]), inner_h) - off_h, 0.0, 100.0)


static func _fit(v: float, lo: float, hi: float, inner: float) -> float:
	if hi - lo <= inner * 2.0:
		return (lo + hi) / 2.0
	return clampf(v, lo + inner, hi - inner)


# ---------------------------------------------------------------- local climate

## Recomputes local heat and forest microclimate for every tile, and the heat
## sources (kept for the tile panel's breakdown).
static func refresh(world: World) -> void:
	var map: HexMap = world.map
	var n: int = map.size()
	world.local_temp.resize(n)
	world.local_temp.fill(0.0)
	world.local_hum.resize(n)
	world.local_hum.fill(0.0)
	world.own_temp.resize(n)
	world.own_temp.fill(0.0)
	world.own_hum.resize(n)
	world.own_hum.fill(0.0)
	var sources: Array = heat_sources(world)
	world.heat_sources = sources
	for src: Array in sources:
		_spread(world, src[0] as Vector2i, float(src[1]), int(src[2]), world.local_temp)
	# Forests and other microclimates; massifs act stronger.
	var massif: Dictionary = forest_massifs(world)
	var m_size: int = int(_r(world, "forests.massif_size", 6))
	var m_pct: float = _rf(world, "forests.massif_pct", 150.0) / 100.0
	var m_rain: float = _rf(world, "forests.massif_rain", 5.0)
	for i: int in n:
		var td: Dictionary = world.data.find("terrain", map.terrain[i])
		var mc: Dictionary = td.get("microclimate", {})
		if mc.is_empty():
			continue
		var cell: Vector2i = map.cell_of(i)
		var k: float = m_pct if int(massif.get(cell, 0)) >= m_size else 1.0
		var own_t: float = float(mc.get("temp", 0.0)) * k
		var own_h: float = float(mc.get("humidity", 0.0)) * k
		world.local_temp[i] += own_t
		world.local_hum[i] += own_h
		world.own_temp[i] += own_t
		world.own_hum[i] += own_h
		var nt: float = float(mc.get("near_temp", 0.0)) * k
		var nh: float = float(mc.get("near_humidity", 0.0)) * k + (m_rain if k > 1.0 else 0.0)
		if nt != 0.0 or nh != 0.0:
			for c: Vector2i in map.neighbors(cell):
				if map.in_bounds(c):
					var j: int = map.index_of(c)
					world.local_temp[j] += nt
					world.local_hum[j] += nh
	world.warming = world.emissions * _rf(world, "heat.warming_per_emission", 0.00002)


static func _spread(world: World, center: Vector2i, amount: float, radius: int, out: PackedFloat32Array) -> void:
	var map: HexMap = world.map
	for c: Vector2i in map.cells_in_radius(center, radius):
		if not map.in_bounds(c):
			continue
		var d: int = map.distance(center, c)
		out[map.index_of(c)] += amount / pow(2.0, float(d))


## Every source of local heat: [cell, deg C at the source, radius, kind].
static func heat_sources(world: World) -> Array:
	var out: Array = []
	var per_citizen: float = _rf(world, "heat.per_citizen", 0.1)
	var ind_tech: String = str(_r(world, "heat.industrial_tech", "industrialization"))
	var clean_tech: String = str(_r(world, "heat.clean_tech", "renewable_energy"))
	var big: int = int(_r(world, "heat.city_radius_from", 8))
	var industry: float = _rf(world, "heat.industry", 1.5)
	var bheat: Dictionary = _r(world, "heat.buildings", {})
	for c: City in world.cities.values():
		var p: Player = world.player(c.owner)
		var industrial: bool = p != null and p.knows(ind_tech)
		var clean: float = 0.5 if p != null and p.knows(clean_tech) else 1.0
		out.append([c.cell, float(c.size) * per_citizen * (2.0 if industrial else 1.0), 2 if c.size >= big else 1, "city"])
		if industrial:
			for dc: Vector2i in c.districts:
				if str(c.districts[dc]) == "industrial":
					out.append([dc, industry * clean, 2, "industry"])
		for b: String in c.buildings:
			if bheat.has(b):
				out.append([c.cell, float(bheat[b]) * clean, 2, "industry"])
	var mine: float = _rf(world, "heat.mine", 0.5)
	var farm: float = _rf(world, "heat.farm", 0.2)
	for cell: Vector2i in world.map.improvements:
		var land: String = world.map.improvement_at(cell, "land")
		if land == "mine":
			out.append([cell, mine, 1, "mine"])
		elif land == "farm":
			out.append([cell, farm, 0, "farm"])
	var cleared: float = _rf(world, "heat.cleared", 0.5)
	for cc: Vector2i in world.cleared:
		out.append([cc, cleared, 0, "cleared"])
	return out


## Sizes of connected forest areas: cell -> size of its massif.
static func forest_massifs(world: World) -> Dictionary:
	var map: HexMap = world.map
	var size_of: Dictionary = {}
	for i: int in map.size():
		var start: Vector2i = map.cell_of(i)
		if size_of.has(start) or not map.terrain[i] in WILD_FORESTS:
			continue
		var comp: Array[Vector2i] = [start]
		var seen: Dictionary = {start: true}
		var k := 0
		while k < comp.size():
			for nb: Vector2i in map.neighbors(comp[k]):
				var w: Vector2i = map.wrap_cell(nb)
				if map.in_bounds(w) and not seen.has(w) and map.terrain_at(w) in WILD_FORESTS:
					seen[w] = true
					comp.append(w)
			k += 1
		for c: Vector2i in comp:
			size_of[c] = comp.size()
	return size_of


## Parts of a tile's temperature for the tile panel: [[key, deg C], ...].
static func temp_breakdown(world: World, cell: Vector2i) -> Array:
	var map: HexMap = world.map
	var i: int = map.index_of(map.wrap_cell(cell))
	var parts: Dictionary = {}
	for src: Array in world.heat_sources:
		var d: int = map.distance(src[0] as Vector2i, cell)
		if d <= int(src[2]):
			parts[src[3]] = float(parts.get(src[3], 0.0)) + float(src[1]) / pow(2.0, float(d))
	var heat_sum := 0.0
	for k: String in parts:
		heat_sum += float(parts[k])
	var out: Array = [["base", map.temperature[i] if map.has_climate() else 15.0]]
	for k2: String in ["city", "industry", "mine", "farm", "cleared"]:
		if absf(float(parts.get(k2, 0.0))) >= 0.05:
			out.append([k2, float(parts[k2])])
	var forest: float = world.local_temp[i] - heat_sum if i < world.local_temp.size() else 0.0
	if absf(forest) >= 0.05:
		out.append(["forest", forest])
	if absf(world.warming) >= 0.05:
		out.append(["warming", world.warming])
	return out


# ---------------------------------------------------------------- once a round

static func update_all(world: World) -> void:
	refresh(world)
	_emissions(world)
	_fertility(world)
	_fires(world)
	_drift(world)
	_timers(world)
	Volcanoes.update_all(world)


static func _emissions(world: World) -> void:
	var per: float = _rf(world, "heat.emission_per_heat", 1.0)
	var total := 0.0
	for src: Array in world.heat_sources:
		if src[3] != "city":
			var oc: City = world.city(world.tile_city_id(src[0] as Vector2i))
			total += float(src[1]) * (float(ClimateChange.emission_pct(world, oc.owner)) / 100.0 if oc != null else 1.0)
	var forests := 0
	for t: String in world.map.terrain:
		if t in WILD_FORESTS:
			forests += 1
	if Congress.active(world, "climate_accord"):
		total *= 0.5
	world.emissions = maxf(0.0, world.emissions + total * per - float(forests) * _rf(world, "heat.forest_absorb", 0.02))


static func _fertility(world: World) -> void:
	var map: HexMap = world.map
	if not map.has_soils():
		return
	var worked: Dictionary = {}
	var industrial: Array[Vector2i] = []
	var ind_tech: String = str(_r(world, "heat.industrial_tech", "industrialization"))
	for c: City in world.cities.values():
		for wc: Vector2i in c.worked:
			worked[wc] = c.owner
		var p: Player = world.player(c.owner)
		if p != null and p.knows(ind_tech):
			for dc: Vector2i in c.districts:
				if str(c.districts[dc]) == "industrial":
					industrial.append(dc)
	var deplete: float = _rf(world, "fertility.farm_depletion", 0.15)
	var gain: float = _rf(world, "fertility.fertilizer_gain", 0.1)
	var rec: float = _rf(world, "fertility.recovery", 0.05)
	var mine_p: float = _rf(world, "fertility.mine_pollution", 0.05)
	var rot: String = str(_r(world, "fertility.rotation_tech", "crop_rotation"))
	var fert: String = str(_r(world, "fertility.fertilizer_tech", "chemistry"))
	for i: int in map.size():
		var s: String = map.soil[i]
		if s.is_empty():
			continue
		var cell: Vector2i = map.cell_of(i)
		var f: float = map.fertility[i]
		var land_imp: String = map.improvement_at(cell, "land")
		if worked.has(cell) and land_imp == "farm":
			var p2: Player = world.player(int(worked[cell]))
			if p2 != null and p2.knows(fert):
				f += gain
			else:
				f -= deplete * (0.5 if p2 != null and p2.knows(rot) else 1.0)
		else:
			var base: float = float(GameData.int_of(world.data.find("soils", s), "fertility", 50))
			f = move_toward(f, base, rec)
		if land_imp == "mine":
			f -= mine_p
		map.fertility[i] = clampf(f, 0.0, 100.0)
	var ind_p: float = _rf(world, "fertility.industry_pollution", 0.1)
	for dc2: Vector2i in industrial:
		for c2: Vector2i in map.cells_in_radius(dc2, 1):
			if map.in_bounds(c2):
				var j: int = map.index_of(c2)
				map.fertility[j] = maxf(0.0, map.fertility[j] - ind_p)


## The climate a tile's terrain answers to: [temperature, humidity] without the
## tile's own microclimate.
static func drift_climate(world: World, i: int) -> Array:
	var map: HexMap = world.map
	return [map.temperature[i] + world.local_temp[i] - world.own_temp[i] + world.warming,
		clampf(map.humidity[i] + world.local_hum[i] - world.own_hum[i], 0.0, 100.0)]


## How far a climate is outside a terrain's envelope (0 inside), in pressure units.
static func outside(world: World, tid: String, t: float, h: float, margins: bool = true) -> float:
	var env: Dictionary = world.data.find("terrain", tid).get("climate", {})
	var mt: float = _rf(world, "transitions.margin_temp", 1.5) if margins else 0.0
	var mh: float = _rf(world, "transitions.margin_humidity", 4.0) if margins else 0.0
	var out := 0.0
	var tr: Array = env.get("temp", [])
	if tr.size() == 2:
		out += maxf(0.0, maxf(float(tr[0]) - mt - t, t - float(tr[1]) - mt)) * _rf(world, "transitions.per_degree", 1.0)
	var hr: Array = env.get("humidity", [])
	if hr.size() == 2:
		out += maxf(0.0, maxf(float(hr[0]) - mh - h, h - float(hr[1]) - mh)) * _rf(world, "transitions.per_humidity", 0.5)
	return out


static func _drift(world: World) -> void:
	var map: HexMap = world.map
	var threshold: float = _rf(world, "transitions.threshold", 100.0)
	var boost: float = _rf(world, "transitions.water_boost", 4.0)
	var decay: float = _rf(world, "transitions.decay", 5.0)
	for i: int in map.size():
		var tid: String = map.terrain[i]
		var td: Dictionary = world.data.find("terrain", tid)
		if (td.get("drifts", []) as Array).is_empty():
			continue
		var cell: Vector2i = map.cell_of(i)
		if world.city_at(cell) != null or not world.district_id_at(cell).is_empty():
			continue
		var cl: Array = drift_climate(world, i)
		var gap: float = outside(world, tid, float(cl[0]), float(cl[1]))
		var p: float = float(world.pressure.get(cell, 0.0))
		if gap > 0.0:
			p += gap * (boost if int(world.water_until.get(cell, -1)) >= world.turn else 1.0)
		else:
			p = maxf(0.0, p - decay)
		if p <= 0.0:
			world.pressure.erase(cell)
			continue
		world.pressure[cell] = p
		if p >= threshold:
			var nxt: String = drift_target(world, cell)
			world.pressure.erase(cell)
			if not nxt.is_empty():
				change_terrain(world, cell, nxt, "msg_terrain_drift")


## The next terrain on the drift graph a tile moves to, or "".
static func drift_target(world: World, cell: Vector2i) -> String:
	var map: HexMap = world.map
	var i: int = map.index_of(map.wrap_cell(cell))
	var tid: String = map.terrain[i]
	var cl: Array = drift_climate(world, i)
	var farmed: bool = not map.improvement_at(cell, "land").is_empty() or _is_worked(world, cell)
	var best := ""
	var best_out: float = outside(world, tid, float(cl[0]), float(cl[1]), false)
	for cand: String in world.data.find("terrain", tid).get("drifts", []):
		var cd: Dictionary = world.data.find("terrain", cand)
		if farmed and bool(cd.get("wild", false)):
			continue
		var o: float = outside(world, cand, float(cl[0]), float(cl[1]), false)
		if o < best_out - 0.001:
			best_out = o
			best = cand
	return best


static func _is_worked(world: World, cell: Vector2i) -> bool:
	var c: City = world.city(world.tile_city_id(cell))
	return c != null and c.worked.has(cell)


## Changes a tile's terrain and drops improvements that cannot stay.
static func change_terrain(world: World, cell: Vector2i, tid: String, msg: String = "") -> void:
	var map: HexMap = world.map
	cell = map.wrap_cell(cell)
	var old: String = map.terrain_at(cell)
	if old == tid:
		return
	map.set_terrain(cell, tid)
	for layer: String in map.improvements_at(cell).keys():
		var imp: Dictionary = world.data.find("improvements", str(map.improvement_at(cell, layer)))
		if not (imp.get("terrain", []) as Array).has(tid) and not imp.is_empty():
			map.set_improvement(cell, layer, "")
	var own: int = world.owner_at(cell)
	if not msg.is_empty() and own >= 0:
		var c: City = world.city(world.tile_city_id(cell))
		world.message(own, msg, [c.name if c != null else "", "terrain:" + old, "terrain:" + tid])
	world.event.emit("terrain_changed", {"cell": cell, "from": old, "to": tid, "owner": own})


static func _fires(world: World) -> void:
	var map: HexMap = world.map
	var pct: float = _rf(world, "forests.fire_pct", 1.0)
	var dh: float = _rf(world, "forests.drought_humidity", 6.0)
	var dt: float = _rf(world, "forests.drought_heat", 2.0)
	var burning: Array[Vector2i] = []
	for i: int in map.size():
		var tid: String = map.terrain[i]
		if not tid in WILD_FORESTS:
			continue
		var env: Dictionary = world.data.find("terrain", tid).get("climate", {})
		var cl: Array = drift_climate(world, i)
		var dry := false
		var hr: Array = env.get("humidity", [])
		var tr: Array = env.get("temp", [])
		if hr.size() == 2 and float(cl[1]) < float(hr[0]) + dh:
			dry = true
		if tr.size() == 2 and float(cl[0]) > float(tr[1]) - dt:
			dry = true
		if dry and world.rng.randf() * 100.0 < pct:
			burning.append(map.cell_of(i))
	var spread: float = _rf(world, "forests.fire_spread_pct", 30.0)
	var burnt: Dictionary = {}
	for c: Vector2i in burning:
		_burn(world, c, burnt)
		for nb: Vector2i in map.neighbors(c):
			var w: Vector2i = map.wrap_cell(nb)
			if map.in_bounds(w) and map.terrain_at(w) in WILD_FORESTS and world.rng.randf() * 100.0 < spread:
				_burn(world, w, burnt)


static func _burn(world: World, cell: Vector2i, burnt: Dictionary) -> void:
	if burnt.has(cell):
		return
	burnt[cell] = true
	var old: String = world.map.terrain_at(cell)
	var to: String = str((_r(world, "forests.clear_to", {}) as Dictionary).get(old, "plains"))
	change_terrain(world, cell, to)
	world.timers[cell] = [world.turn + int(_r(world, "forests.regrow_turns", 25)), "regrow", old]
	var own: int = world.owner_at(cell)
	if own >= 0:
		var c: City = world.city(world.tile_city_id(cell))
		world.message(own, "msg_forest_fire", [c.name if c != null else ""])
	world.event.emit("fire", {"cell": cell, "owner": own})


## Delayed changes: lava cools, lava fields weather, saplings grow, forests
## regrow after fire, old river beds dry.
static func _timers(world: World) -> void:
	var map: HexMap = world.map
	for cell: Vector2i in world.timers.keys():
		var t: Array = world.timers[cell]
		if int(t[0]) > world.turn:
			continue
		world.timers.erase(cell)
		match str(t[1]):
			"lava":
				if map.terrain_at(cell) == "lava":
					change_terrain(world, cell, "basalt")
					world.timers[cell] = [world.turn + int(_r(world, "volcanoes.field_turns", 40)), "field", ""]
			"field":
				if map.terrain_at(cell) == "basalt":
					var to: String = best_fit(world, cell, ["grassland", "plains", "steppe", "tundra", "desert"])
					change_terrain(world, cell, to, "msg_lava_field")
					if map.has_soils():
						var i: int = map.index_of(cell)
						map.soil[i] = "volcanic"
						map.fertility[i] = maxf(map.fertility[i], 95.0)
			"saplings":
				if map.improvement_at(cell, "land") == "saplings":
					map.set_improvement(cell, "land", "")
					change_terrain(world, cell, best_fit(world, cell, WILD_FORESTS), "msg_forest_grown")
					world.cleared.erase(cell)
			"regrow":
				var old: String = str(t[2])
				if map.improvement_at(cell, "land").is_empty() and not _is_worked(world, cell) and world.city_at(cell) == null \
						and world.district_id_at(cell).is_empty():
					change_terrain(world, cell, old)
			"plantation":
				Trade.ripen(world, cell, str(t[2]))
			"dry":
				if map.has_river(cell) and not _has_inflow(map, cell):
					var down: Vector2i = map.rivers[cell]
					map.remove_river(cell)
					add_water(world, cell, -1.0)
					if down != cell and map.has_river(down) and not _has_inflow(map, down):
						world.timers[down] = [world.turn + 2, "dry", ""]


## The candidate terrain whose envelope fits the tile's climate best.
static func best_fit(world: World, cell: Vector2i, cands: Array) -> String:
	var i: int = world.map.index_of(world.map.wrap_cell(cell))
	var cl: Array = drift_climate(world, i)
	var best: String = str(cands[0])
	var best_out := INF
	for c: String in cands:
		var o: float = outside(world, c, float(cl[0]), float(cl[1]), false)
		if o < best_out:
			best_out = o
			best = c
	return best


static func _has_inflow(map: HexMap, cell: Vector2i) -> bool:
	for c: Vector2i in map.rivers:
		if c != cell and map.rivers[c] == cell:
			return true
	return false


## New water (k > 0) or lost water (k < 0) at a tile: humidity around it moves
## and the tiles change faster for a while.
static func add_water(world: World, cell: Vector2i, k: float) -> void:
	var map: HexMap = world.map
	if not map.has_climate():
		return
	var amounts: Array[float] = [_rf(world, "water.own", 30.0), _rf(world, "water.near", 15.0), _rf(world, "water.far", 6.0)]
	var until: int = world.turn + int(_r(world, "transitions.water_turns", 20))
	for c: Vector2i in map.cells_in_radius(cell, 2):
		if not map.in_bounds(c):
			continue
		var i: int = map.index_of(c)
		map.humidity[i] = clampf(map.humidity[i] + amounts[map.distance(cell, c)] * k, 0.0, 100.0)
		world.water_until[c] = until


# ---------------------------------------------------------------- terraforming

static func can_terraform(world: World, cell: Vector2i, kind: String) -> bool:
	var map: HexMap = world.map
	match kind:
		"plant_forest":
			return map.improvement_at(cell, "land").is_empty()
		"canal":
			if map.has_river(cell):
				return false
			for nb: Vector2i in map.neighbors(cell):
				if map.in_bounds(map.wrap_cell(nb)) and map.has_river(nb):
					return true
			return false
		"divert":
			return map.has_river(cell) and divert_target(world, cell).x >= 0
		"dam":
			return map.has_river(cell) and map.improvement_at(cell, "land") != "dam_works" and dam_flood_cell(world, cell).x >= 0
	return true


## Where a diverted river would flow: a neighbor that is water or another
## river (not its own course), or (-1, -1).
static func divert_target(world: World, cell: Vector2i) -> Vector2i:
	var map: HexMap = world.map
	cell = map.wrap_cell(cell)
	var down: Vector2i = map.rivers.get(cell, cell)
	for nb: Vector2i in map.neighbors(cell):
		var w: Vector2i = map.wrap_cell(nb)
		if not map.in_bounds(w) or w == down or map.rivers.get(w, Vector2i(-9, -9)) == cell:
			continue
		if not world.is_land(w) or map.has_river(w):
			if _downstream_has(map, w, cell):
				continue
			return w
	return Vector2i(-1, -1)


static func _downstream_has(map: HexMap, start: Vector2i, target: Vector2i) -> bool:
	var c: Vector2i = start
	for k: int in 400:
		if c == target:
			return true
		if not map.rivers.has(c) or map.rivers[c] == c:
			return false
		c = map.rivers[c]
	return false


## The tile a dam floods: the biggest river flowing into this one, if it is
## free land (no city or district).
static func dam_flood_cell(world: World, cell: Vector2i) -> Vector2i:
	var map: HexMap = world.map
	cell = map.wrap_cell(cell)
	var best := Vector2i(-1, -1)
	var best_size := 0
	for c: Vector2i in map.rivers:
		if map.rivers[c] == cell and c != cell and world.is_land(c) and world.city_at(c) == null and world.district_id_at(c).is_empty():
			if map.river_size(c) > best_size:
				best_size = map.river_size(c)
				best = c
	return best


## Finishes terraform work on a tile.
static func terraform(world: World, cell: Vector2i, kind: String, pid: int) -> void:
	var map: HexMap = world.map
	cell = map.wrap_cell(cell)
	match kind:
		"clear_forest":
			var old: String = map.terrain_at(cell)
			change_terrain(world, cell, str((_r(world, "forests.clear_to", {}) as Dictionary).get(old, "plains")))
			world.cleared[cell] = true
			var dry: float = _rf(world, "forests.clear_humidity", -8.0)
			if map.has_climate():
				for c: Vector2i in map.cells_in_radius(cell, 1):
					if map.in_bounds(c):
						var i: int = map.index_of(c)
						map.humidity[i] = clampf(map.humidity[i] + (dry if c == cell else dry * 0.4), 0.0, 100.0)
			var city: City = _nearest_city(world, cell, pid)
			if city != null:
				city.shields += int(_r(world, "forests.clear_shields", 20))
				world.message(pid, "msg_forest_cleared", [city.name, int(_r(world, "forests.clear_shields", 20))])
		"plant_forest":
			map.set_improvement(cell, "land", "saplings")
			world.timers[cell] = [world.turn + int(_r(world, "forests.sapling_turns", 12)), "saplings", ""]
		"drain_swamp":
			change_terrain(world, cell, "grassland")
			if map.has_climate():
				var j: int = map.index_of(cell)
				map.humidity[j] = clampf(map.humidity[j] - 15.0, 0.0, 100.0)
			if map.has_soils():
				var k: int = map.index_of(cell)
				map.fertility[k] = maxf(map.fertility[k], 75.0)
		"canal":
			for nb: Vector2i in map.neighbors(cell):
				var w: Vector2i = map.wrap_cell(nb)
				if map.in_bounds(w) and map.has_river(w):
					map.rivers[cell] = w
					map.rivers_changed()
					add_water(world, cell, 1.0)
					break
		"divert":
			var to: Vector2i = divert_target(world, cell)
			if to.x < 0:
				return
			var old_down: Vector2i = map.rivers.get(cell, cell)
			map.rivers[cell] = to
			map.rivers_changed()
			if world.is_land(to):
				add_water(world, to, 1.0)
			if old_down != cell and map.has_river(old_down) and not _has_inflow(map, old_down):
				world.timers[old_down] = [world.turn + 15, "dry", ""]
		"dam":
			var flood: Vector2i = dam_flood_cell(world, cell)
			if flood.x < 0:
				return
			map.set_improvement(cell, "land", "dam_works")
			for u: Unit in world.units_at(flood):
				world.remove_unit(u.id)
			for layer: String in map.improvements_at(flood).keys():
				map.set_improvement(flood, layer, "")
			map.rivers.erase(flood)
			change_terrain(world, flood, "lake")
			map.rivers_changed()
			add_water(world, flood, 1.0)
	world.event.emit("terraformed", {"cell": cell, "kind": kind, "owner": pid})


static func _nearest_city(world: World, cell: Vector2i, pid: int) -> City:
	var best: City = null
	var best_d := 1 << 20
	for c: City in world.cities_of(pid):
		var d: int = world.map.distance(c.cell, cell)
		if d < best_d:
			best_d = d
			best = c
	return best


# ---------------------------------------------------------------- yields and info

## Food change from fertility on a tile that grows food.
static func fertility_food(world: World, cell: Vector2i, food: int) -> int:
	var map: HexMap = world.map
	if not map.has_soils() or food <= 0:
		return 0
	var f: float = map.fertility[map.index_of(map.wrap_cell(cell))]
	if f >= _rf(world, "fertility.bonus_from", 75.0):
		return 1
	if f < _rf(world, "fertility.penalty_below", 20.0):
		return -1
	return 0


## Rough turns until a tile drifts and into what: [terrain id, turns], or [].
static func drift_forecast(world: World, cell: Vector2i) -> Array:
	var map: HexMap = world.map
	var i: int = map.index_of(map.wrap_cell(cell))
	var tid: String = map.terrain[i]
	var cl: Array = drift_climate(world, i)
	var gap: float = outside(world, tid, float(cl[0]), float(cl[1]))
	if gap <= 0.0:
		return []
	var nxt: String = drift_target(world, cell)
	if nxt.is_empty():
		return []
	var rate: float = gap * (_rf(world, "transitions.water_boost", 4.0) if int(world.water_until.get(cell, -1)) >= world.turn else 1.0)
	var left: float = _rf(world, "transitions.threshold", 100.0) - float(world.pressure.get(cell, 0.0))
	return [nxt, maxi(1, ceili(left / maxf(0.01, rate)))]
