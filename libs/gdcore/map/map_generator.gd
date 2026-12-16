class_name MapGenerator
extends RefCounted
## Procedural hex world from a preset in maps/generators/*.yaml.
## Deterministic for a given seed: elevation from noise plus continent blobs,
## climate from latitude and moisture noise, lakes in low basins, rivers flowing
## downhill into the sea or a lake (big ones may end in a delta), mountain
## streams joining rivers, oases in deserts, resources weighted by frequency.

const OCEAN: String = "ocean"


static func generate(data: GameData, preset: Dictionary, seed_: int, width: int = 0, height: int = 0) -> HexMap:
	var w: int = width if width > 0 else int(preset.get("width", 80))
	var h: int = height if height > 0 else int(preset.get("height", 50))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var m := HexMap.filled(w, h, OCEAN)
	m.wrap_x = bool(preset.get("wrap_x", true))
	m.name = "%s #%d" % [GameData.text_of(preset, "name", "en"), seed_]
	var land_lookup: Dictionary = {}
	for t: Dictionary in data.all("terrain"):
		land_lookup[t["id"]] = t.get("domain", "land") == "land"
	m.land_lookup = land_lookup

	var elev: PackedFloat32Array = _elevation(preset, rng, w, h, seed_)
	var land_ratio: float = float(preset.get("land_ratio", 0.3))
	var polar: int = int(preset.get("polar_rows", 1))

	# Sea level at the land_ratio quantile.
	var sorted_e: PackedFloat32Array = elev.duplicate()
	sorted_e.sort()
	var sea: float = sorted_e[clampi(int((1.0 - land_ratio) * sorted_e.size()), 0, sorted_e.size() - 1)]
	var land_cells: Array[int] = []
	for i: int in elev.size():
		if elev[i] > sea:
			land_cells.append(i)

	# Moisture and temperature noise.
	var moist := FastNoiseLite.new()
	moist.seed = seed_ + 101
	moist.frequency = float(preset.get("noise_frequency", 0.04)) * 1.5
	var temp_noise := FastNoiseLite.new()
	temp_noise.seed = seed_ + 202
	temp_noise.frequency = float(preset.get("noise_frequency", 0.04))

	# Relief: highest land becomes mountains, then hills.
	var land_e: Array = []
	for i2: int in land_cells:
		land_e.append([elev[i2], i2])
	land_e.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var n_mount: int = int(float(land_cells.size()) * float(preset.get("mountain_ratio", 0.07)))
	var n_hill: int = int(float(land_cells.size()) * float(preset.get("hill_ratio", 0.12)))
	var relief: Dictionary = {}
	for k: int in land_e.size():
		var idx: int = land_e[k][1]
		if k < n_mount:
			relief[idx] = "mountains"
		elif k < n_mount + n_hill:
			relief[idx] = "hills"

	# Base climate.
	var forest_candidates: Array = []
	var temps: Dictionary = {}   # land index -> temperature 0..1
	for i3: int in land_cells:
		var cell: Vector2i = m.cell_of(i3)
		var lat: float = absf(float(cell.y) - float(h - 1) / 2.0) / (float(h) / 2.0)
		var temp: float = 1.0 - lat + _cyl(temp_noise, cell, w) * 0.15
		var wet: float = (_cyl(moist, cell, w) + 1.0) / 2.0
		temps[i3] = temp
		var t: String
		if relief.has(i3):
			t = relief[i3]
		elif temp < 0.12:
			t = "arctic"
		elif temp < 0.28:
			t = "tundra"
		elif temp > 0.72 and wet < 0.38:
			t = "desert"
		elif temp > 0.7 and wet > 0.68:
			t = "jungle"
		elif wet > 0.78:
			t = "swamp"
		elif wet > 0.5:
			t = "grassland"
		elif temp > 0.4 and temp < 0.72 and wet < 0.4:
			t = "steppe"
		else:
			t = "plains"
		m.terrain[i3] = t
		if t in ["grassland", "plains"]:
			forest_candidates.append([wet + rng.randf() * 0.2, i3])
	forest_candidates.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var n_forest: int = int(float(land_cells.size()) * float(preset.get("forest_ratio", 0.18)))
	for k2: int in mini(n_forest, forest_candidates.size()):
		var fi: int = int(forest_candidates[k2][1])
		# Cold forests are taiga.
		m.terrain[fi] = "taiga" if float(temps.get(fi, 0.5)) < 0.42 else "forest"

	# Polar ice rows.
	for y: int in polar:
		for x: int in w:
			m.set_terrain(Vector2i(x, y), "arctic")
			m.set_terrain(Vector2i(x, h - 1 - y), "arctic")

	_lakes(m, preset, rng, elev, land_cells.size())
	_rivers(m, preset, rng, elev, land_cells.size())
	_streams(m, preset, rng, elev)
	_deltas(m, preset, rng)
	_oases(m, preset, rng)
	_highlands(m, preset, rng, elev, temps)
	_canyons(m, preset, rng, land_cells.size())
	_palms(m, preset, rng, temps)
	_sea_depths(m, preset)
	_resources(m, data, preset, rng)
	Climate.derive(m, data, seed_ + 303)
	LivingMap.derive_soils(m, data, seed_ + 404)
	_crops_by_climate(m, data)
	Volcanoes.ensure(m, data, seed_ + 505)
	Volcanoes.place_underwater(m, data, rng)
	NaturalWonders.place_all(m, data, rng)
	return m


## Elevation: cylindrical noise (wraps on x) plus soft continent blobs.
static func _elevation(preset: Dictionary, rng: RandomNumberGenerator, w: int, h: int, seed_: int) -> PackedFloat32Array:
	var noise := FastNoiseLite.new()
	noise.seed = seed_
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = float(preset.get("noise_frequency", 0.04))
	noise.fractal_octaves = int(preset.get("noise_octaves", 4))
	var n_cont: int = maxi(1, int(preset.get("continents", 3)))
	var centers: Array[Vector2] = []
	for i: int in n_cont:
		centers.append(Vector2(rng.randf_range(0.0, float(w)), rng.randf_range(float(h) * 0.2, float(h) * 0.8)))
	var land_area: float = float(w * h) * float(preset.get("land_ratio", 0.3))
	var radius: float = sqrt(land_area / float(n_cont) / PI) * 1.6
	var out := PackedFloat32Array()
	out.resize(w * h)
	for y: int in h:
		for x: int in w:
			var cell := Vector2i(x, y)
			var p := Vector2(float(x) + (0.5 if (y & 1) == 1 else 0.0), float(y) * 0.866)
			var blob := 0.0
			for c: Vector2 in centers:
				var dx: float = absf(p.x - c.x)
				dx = minf(dx, float(w) - dx)
				var d: float = Vector2(dx, p.y - c.y * 0.866).length()
				blob = maxf(blob, 1.0 - d / radius)
			var edge: float = minf(float(y), float(h - 1 - y)) / maxf(1.0, float(h) * 0.12)
			var e: float = _cyl(noise, cell, w) * 0.55 + blob * 0.9 - (1.0 - minf(edge, 1.0)) * 0.6
			out[y * w + x] = e
	return out


## Noise sampled on a cylinder so the map wraps seamlessly on x.
static func _cyl(noise: FastNoiseLite, cell: Vector2i, w: int) -> float:
	var angle: float = TAU * float(cell.x) / float(w)
	var r: float = float(w) / TAU
	return noise.get_noise_3d(cos(angle) * r, sin(angle) * r, float(cell.y) * 0.866)


static func _rivers(m: HexMap, preset: Dictionary, rng: RandomNumberGenerator, elev: PackedFloat32Array, land_count: int) -> void:
	var count: int = int(float(land_count) / 1000.0 * float(preset.get("rivers_per_1000", 3)) + 0.5)
	var sources: Array[int] = []
	for i: int in m.size():
		if m.terrain[i] in ["hills", "mountains"]:
			sources.append(i)
	var made := 0
	var attempts := 0
	while made < count and attempts < count * 20 and not sources.is_empty():
		attempts += 1
		var start: Vector2i = m.cell_of(sources[rng.randi_range(0, sources.size() - 1)])
		# Rivers start next to the high ground.
		var first: Vector2i = Vector2i(-1, -1)
		for n: Vector2i in m.neighbors(start):
			if m.is_land_index(m.index_of(n)) and not m.terrain_at(n) in ["mountains", "arctic"] and not m.has_river(n):
				first = n
				break
		if first.x < 0:
			continue
		var path: Array = [[first.x, first.y]]
		var visited: Dictionary = {first: true}
		var cur: Vector2i = first
		var reached_water := false
		for step: int in 30:
			var best := Vector2i(-1, -1)
			var best_e := INF
			for n2: Vector2i in m.neighbors(cur):
				if visited.has(n2) or m.terrain_at(n2) == "mountains":
					continue
				var e: float = elev[m.index_of(n2)] + rng.randf() * 0.02
				if not m.is_land_index(m.index_of(n2)):
					e -= 10.0
				if m.has_river(n2):
					e -= 5.0
				if e < best_e:
					best_e = e
					best = n2
			if best.x < 0:
				break
			path.append([best.x, best.y])
			visited[best] = true
			if not m.is_land_index(m.index_of(best)) or m.has_river(best):
				reached_water = true
				break
			cur = best
		if reached_water and path.size() >= 4:
			m.add_river(path)
			made += 1
		elif path.size() >= 5 and rng.randf() < float(preset.get("river_lake_chance", 0.5)):
			# Stuck in a basin: the river ends in a lake.
			var last: Array = path[path.size() - 1]
			var lc := Vector2i(int(last[0]), int(last[1]))
			if not _coastal(m, lc):
				m.set_terrain(lc, LAKE)
				m.add_river(path)
				made += 1


const LAKE: String = "lake"


static func _coastal(m: HexMap, cell: Vector2i) -> bool:
	for n: Vector2i in m.neighbors(cell):
		if m.terrain_at(n) == OCEAN:
			return true
	return false


## Lakes in low inland basins: a local elevation minimum grows into 1-4 cells.
static func _lakes(m: HexMap, preset: Dictionary, rng: RandomNumberGenerator, elev: PackedFloat32Array, land_count: int) -> void:
	var count: int = int(float(land_count) / 1000.0 * float(preset.get("lakes_per_1000", 2)) + 0.5)
	var basins: Array[Vector2i] = []
	for i: int in m.size():
		var cell: Vector2i = m.cell_of(i)
		if not m.terrain[i] in ["grassland", "plains", "forest", "tundra", "swamp", "jungle"] or _coastal(m, cell):
			continue
		var lowest := true
		for n: Vector2i in m.neighbors(cell):
			if m.is_land_index(m.index_of(n)) and elev[m.index_of(n)] < elev[i]:
				lowest = false
				break
		if lowest:
			basins.append(cell)
	for k: int in mini(count, basins.size()):
		var at: Vector2i = basins.pop_at(rng.randi_range(0, basins.size() - 1))
		var lake: Array[Vector2i] = [at]
		m.set_terrain(at, LAKE)
		for g: int in rng.randi_range(0, 3):
			var grow := Vector2i(-1, -1)
			var low := INF
			for c: Vector2i in lake:
				for n2: Vector2i in m.neighbors(c):
					if m.is_land_index(m.index_of(n2)) and not _coastal(m, n2) and not m.terrain_at(n2) in ["mountains", "hills", "arctic"] and elev[m.index_of(n2)] < low:
						low = elev[m.index_of(n2)]
						grow = n2
			if grow.x < 0:
				break
			m.set_terrain(grow, LAKE)
			lake.append(grow)


## Mountain streams: short runs from the high ground that join a river.
static func _streams(m: HexMap, preset: Dictionary, rng: RandomNumberGenerator, elev: PackedFloat32Array) -> void:
	var sources: Array[Vector2i] = []
	for i: int in m.size():
		if m.terrain[i] == "mountains" or m.terrain[i] == "hills":
			sources.append(m.cell_of(i))
	var wanted: int = int(float(m.rivers.size()) * float(preset.get("streams_per_river_cell", 0.12)))
	var made := 0
	var attempts := 0
	while made < wanted and attempts < wanted * 30 and not sources.is_empty():
		attempts += 1
		var top: Vector2i = sources[rng.randi_range(0, sources.size() - 1)]
		var start := Vector2i(-1, -1)
		for n: Vector2i in m.neighbors(top):
			if m.is_land_index(m.index_of(n)) and not m.has_river(n) and not m.terrain_at(n) in ["mountains", "arctic"]:
				start = n
				break
		if start.x < 0:
			continue
		var path: Array = [[start.x, start.y]]
		var cur: Vector2i = start
		var visited: Dictionary = {start: true}
		var joined := false
		for step: int in 6:
			var best := Vector2i(-1, -1)
			var best_e := INF
			for n2: Vector2i in m.neighbors(cur):
				if visited.has(n2) or not m.is_land_index(m.index_of(n2)) or m.terrain_at(n2) == "mountains":
					continue
				var e: float = elev[m.index_of(n2)] + rng.randf() * 0.03 - (5.0 if m.has_river(n2) else 0.0)
				if e < best_e:
					best_e = e
					best = n2
			if best.x < 0:
				break
			path.append([best.x, best.y])
			visited[best] = true
			if m.has_river(best):
				joined = true
				break
			cur = best
		if joined and path.size() >= 2:
			m.add_river(path)
			made += 1


## Big rivers reaching the sea where the coast is open may fan out into a delta.
static func _deltas(m: HexMap, preset: Dictionary, rng: RandomNumberGenerator) -> void:
	var min_size: int = int(preset.get("delta_min_river", 6))
	for cell: Vector2i in m.rivers.keys():
		var water: Vector2i = m.mouth_water(cell)
		if water.x < 0 or m.terrain_at(water) != OCEAN or m.river_size(cell) < min_size:
			continue
		var sea := 0
		for n: Vector2i in m.neighbors(cell):
			if m.terrain_at(n) == OCEAN:
				sea += 1
		if sea >= 2 and rng.randf() < float(preset.get("delta_chance", 0.6)):
			m.deltas[cell] = true
			if not m.terrain_at(cell) in ["hills", "mountains", "arctic", "tundra"]:
				m.set_terrain(cell, "grassland")


## Oases: springs scattered through deserts away from other water.
static func _oases(m: HexMap, preset: Dictionary, rng: RandomNumberGenerator) -> void:
	var chance: float = float(preset.get("oasis_chance", 0.05))
	for i: int in m.size():
		if m.terrain[i] != "desert":
			continue
		var cell: Vector2i = m.cell_of(i)
		if m.has_river(cell) or rng.randf() >= chance:
			continue
		var wet := false
		for n: Vector2i in m.neighbors(cell):
			if m.has_river(n) or m.terrain_at(n) in [OCEAN, LAKE, "oasis"]:
				wet = true
				break
		if not wet:
			m.terrain[i] = "oasis"


## The highest and the coldest mountains carry snow peaks; a few mountains are volcanoes.
static func _highlands(m: HexMap, preset: Dictionary, rng: RandomNumberGenerator, elev: PackedFloat32Array, temps: Dictionary) -> void:
	var mounts: Array = []
	for i: int in m.size():
		if m.terrain[i] == "mountains":
			mounts.append([elev[i], i])
	mounts.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var n_snow: int = int(float(mounts.size()) * float(preset.get("snow_peak_ratio", 0.25)))
	for k: int in mounts.size():
		var i2: int = mounts[k][1]
		if k < n_snow or float(temps.get(i2, 0.5)) < 0.3:
			m.terrain[i2] = "snow_mountains"
		elif rng.randf() < float(preset.get("volcano_chance", 0.08)):
			m.terrain[i2] = "volcano"


## Canyons: short gorges winding through dry lands near the hills.
static func _canyons(m: HexMap, preset: Dictionary, rng: RandomNumberGenerator, land_count: int) -> void:
	var count: int = int(float(land_count) / 1000.0 * float(preset.get("canyons_per_1000", 1.5)) + 0.5)
	var dry: Array[Vector2i] = []
	for i: int in m.size():
		if m.terrain[i] in ["desert", "steppe", "plains"]:
			var c: Vector2i = m.cell_of(i)
			for n: Vector2i in m.neighbors(c):
				if m.terrain_at(n) in ["hills", "mountains"]:
					dry.append(c)
					break
	for k: int in count:
		if dry.is_empty():
			return
		var cur: Vector2i = dry[rng.randi_range(0, dry.size() - 1)]
		for step: int in rng.randi_range(2, 4):
			if m.has_river(cur) or not m.terrain_at(cur) in ["desert", "steppe", "plains"]:
				break
			m.set_terrain(cur, "canyon")
			var nexts: Array[Vector2i] = []
			for n2: Vector2i in m.neighbors(cur):
				if m.terrain_at(n2) in ["desert", "steppe", "plains"] and not m.has_river(n2):
					nexts.append(n2)
			if nexts.is_empty():
				break
			cur = nexts[rng.randi_range(0, nexts.size() - 1)]


## Palm groves on warm coasts.
static func _palms(m: HexMap, preset: Dictionary, rng: RandomNumberGenerator, temps: Dictionary) -> void:
	for i: int in m.size():
		if not m.terrain[i] in ["grassland", "plains"] or float(temps.get(i, 0.0)) < 0.66:
			continue
		if _coastal(m, m.cell_of(i)) and rng.randf() < float(preset.get("palm_chance", 0.35)):
			m.terrain[i] = "palm_grove"


## Sea next to land is shallow; open water far from any land is deep ocean.
static func _sea_depths(m: HexMap, preset: Dictionary) -> void:
	var far: int = int(preset.get("deep_distance", 4))
	var dist: Dictionary = {}
	var frontier: Array[Vector2i] = []
	for i: int in m.size():
		if m.is_land_index(i) or m.terrain[i] == LAKE:
			var c: Vector2i = m.cell_of(i)
			dist[c] = 0
			frontier.append(c)
	while not frontier.is_empty():
		var nxt: Array[Vector2i] = []
		for c2: Vector2i in frontier:
			for n: Vector2i in m.neighbors(c2):
				if not dist.has(n):
					dist[n] = int(dist[c2]) + 1
					nxt.append(n)
		frontier = nxt
	for i2: int in m.size():
		if m.terrain[i2] != OCEAN:
			continue
		var d: int = int(dist.get(m.cell_of(i2), 99))
		if d == 1:
			m.terrain[i2] = "shallow_sea"
		elif d >= far:
			m.terrain[i2] = "deep_ocean"


static func _resources(m: HexMap, data: GameData, preset: Dictionary, rng: RandomNumberGenerator) -> void:
	var density: float = float(preset.get("resource_density", 0.08))
	var by_terrain: Dictionary = {}
	for r: Dictionary in data.all("resources"):
		for t: String in r.get("terrain", []):
			var list: Array = by_terrain.get(t, [])
			list.append(r)
			by_terrain[t] = list
	for i: int in m.size():
		# Water gets fewer specials so the sea is not covered with fish.
		var d: float = density if m.is_land_index(i) else density * 0.35
		if rng.randf() > d:
			continue
		var options: Array = by_terrain.get(m.terrain[i], [])
		if options.is_empty():
			continue
		var total := 0
		for r2: Dictionary in options:
			total += GameData.int_of(r2, "frequency", 1)
		var pick: int = rng.randi_range(1, maxi(1, total))
		for r3: Dictionary in options:
			pick -= GameData.int_of(r3, "frequency", 1)
			if pick <= 0:
				m.resources[m.cell_of(i)] = r3["id"]
				break


## Crops grow only where their climate fits.
static func _crops_by_climate(m: HexMap, data: GameData) -> void:
	for c: Vector2i in m.resources.keys():
		var cl: Dictionary = data.find("resources", str(m.resources[c])).get("climate", {})
		if cl.is_empty():
			continue
		var i: int = m.index_of(c)
		var tr: Array = cl.get("temp", [])
		var hr: Array = cl.get("humidity", [])
		if (tr.size() == 2 and (m.temperature[i] < float(tr[0]) or m.temperature[i] > float(tr[1]))) \
				or (hr.size() == 2 and (m.humidity[i] < float(hr[0]) or m.humidity[i] > float(hr[1]))):
			m.resources.erase(c)
			m.deposits.erase(c)
