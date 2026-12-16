class_name Climate
extends RefCounted
## Tile climate: temperature in deg C and humidity 0..100 (rules.climate).
##
## The map keeps a base climate per cell (HexMap.temperature / humidity). The
## generator fills it after placing terrain; maps made before climate existed
## get it from derive(). Every value is kept inside the climate envelope of the
## tile's terrain (terrain info.yaml `climate: {temp, humidity}`), so a tundra
## tile is never warm and a desert never wet. Zones (polar ... tropical) come
## from the temperature.

const LAND_SEA: Array[String] = ["ocean", "shallow_sea", "deep_ocean"]


## Fills the map's base climate if it has none.
static func ensure(map: HexMap, data: GameData) -> void:
	if not map.has_climate():
		derive(map, data)


## Computes the base climate of every cell from latitude, relief, the sea and a
## warm current, then clamps it into each terrain's envelope.
static func derive(map: HexMap, data: GameData, seed_: int = 0) -> void:
	var n: int = map.size()
	map.temperature.resize(n)
	map.humidity.resize(n)
	var noise := FastNoiseLite.new()
	noise.seed = seed_ if seed_ != 0 else map.width * 7919 + map.height * 104729 + map.name.hash()
	noise.frequency = 0.08
	var eq: float = float(data.rule("climate.equator_temp", 30))
	var pole: float = float(data.rule("climate.pole_temp", -30))
	var per_elev: float = float(data.rule("climate.per_elevation", -6))
	var pull: float = float(data.rule("climate.coast_pull_pct", 20)) / 100.0
	var coast_t: float = float(data.rule("climate.coast_temp", 12))
	var current: float = float(data.rule("climate.warm_current", 4))
	var amp: float = float(data.rule("climate.noise", 2))
	var land_of: Dictionary = {}
	for td0: Dictionary in data.all("terrain"):
		land_of[td0["id"]] = td0.get("domain", "land") == "land"
	for i: int in n:
		var cell: Vector2i = map.cell_of(i)
		var tid: String = map.terrain[i]
		var td: Dictionary = data.find("terrain", tid)
		var lat: float = latitude(map, cell)
		var nz: float = noise.get_noise_2d(float(cell.x), float(cell.y))
		var t: float = eq + (pole - eq) * lat
		t += float(GameData.int_of(td, "elevation")) * per_elev
		var land: bool = td.get("domain", "land") == "land"
		var near1 := false
		var near2 := false
		if land:
			for c: Vector2i in map.cells_in_radius(cell, 2):
				if c == cell or bool(land_of.get(map.terrain_at(c), false)):
					continue
				if map.distance(c, cell) == 1:
					near1 = true
				else:
					near2 = true
			if near1:
				t += (coast_t - t) * pull
			if lat > 0.35 and lat < 0.85 and _sea_to_west(map, cell, land_of):
				t += current
		t += nz * amp
		var hum: float
		if land:
			hum = 50.0 + 25.0 * cos(lat * PI * 3.0)
			if near1:
				hum += 15.0
			elif near2:
				hum += 8.0
			if map.has_river(cell):
				hum += 15.0
			hum += nz * 10.0
		else:
			hum = 100.0
		var env: Dictionary = td.get("climate", {})
		map.temperature[i] = _clamp_to(t, env.get("temp", []))
		map.humidity[i] = clampf(_clamp_to(hum, env.get("humidity", [])), 0.0, 100.0)


## 0 at the equator, 1 at the poles.
static func latitude(map: HexMap, cell: Vector2i) -> float:
	var half: float = maxf(1.0, float(map.height - 1) / 2.0)
	return clampf(absf(float(cell.y) - half) / half, 0.0, 1.0)


static func _sea_to_west(map: HexMap, cell: Vector2i, land: Dictionary) -> bool:
	for dx: int in [1, 2, 3]:
		var c := Vector2i(cell.x - dx, cell.y)
		if not map.wrap_x and c.x < 0:
			return false
		var tid: String = map.terrain_at(map.wrap_cell(c))
		if LAND_SEA.has(tid):
			return true
		if bool(land.get(tid, false)):
			return false
	return false


static func _clamp_to(v: float, rng: Array) -> float:
	if rng.size() != 2:
		return v
	return clampf(v, float(rng[0]), float(rng[1]))


## Temperature a cell feels (deg C): base climate + local heat and forests + warming.
static func temperature(world: World, cell: Vector2i) -> float:
	var m: HexMap = world.map
	if not m.has_climate():
		return 15.0
	var i: int = m.index_of(m.wrap_cell(cell))
	var local: float = world.local_temp[i] if i < world.local_temp.size() else 0.0
	return m.temperature[i] + local + world.warming


static func humidity(world: World, cell: Vector2i) -> float:
	var m: HexMap = world.map
	if not m.has_climate():
		return 50.0
	var i: int = m.index_of(m.wrap_cell(cell))
	var local: float = world.local_hum[i] if i < world.local_hum.size() else 0.0
	return clampf(m.humidity[i] + local, 0.0, 100.0)


## Zone entry of rules.climate.zones for a temperature.
static func zone_for(data: GameData, t: float) -> Dictionary:
	var zones: Array = data.rule("climate.zones", [])
	for z: Dictionary in zones:
		if t < float(z.get("below", 999)):
			return z
	return zones.back() if not zones.is_empty() else {}


static func zone_id(world: World, cell: Vector2i) -> String:
	return str(zone_for(world.data, temperature(world, cell)).get("id", ""))


## Zone of a city: the zone of its center tile.
static func city_zone(world: World, c: City) -> Dictionary:
	return zone_for(world.data, temperature(world, c.cell))


## Food box multiplier of the city's zone, percent.
static func growth_box_pct(world: World, c: City) -> int:
	return int(city_zone(world, c).get("growth_box_pct", 100))


## Unhappy citizens from tropical disease: large cities before the cure tech.
static func disease_unhappy(world: World, c: City) -> int:
	var z: Dictionary = city_zone(world, c)
	if not z.has("disease_size") or c.size < int(z["disease_size"]):
		return 0
	var cure: String = str(z.get("disease_cured_by", ""))
	if not cure.is_empty() and world.player(c.owner).knows(cure):
		return 0
	return int(z.get("disease_unhappy", 1))


## Blue (cold) to red (hot) ramp for the climate map mode.
static func temp_color(t: float) -> Color:
	var stops: Array = [[-30.0, Color("#2a3cc8")], [-10.0, Color("#4a90e0")], [2.0, Color("#8ad0e0")],
		[15.0, Color("#8ad06a")], [22.0, Color("#e8c23a")], [30.0, Color("#e0502a")], [40.0, Color("#a01818")]]
	if t <= float(stops[0][0]):
		return stops[0][1]
	for i: int in range(1, stops.size()):
		if t <= float(stops[i][0]):
			var a: Array = stops[i - 1]
			var b: Array = stops[i]
			return (a[1] as Color).lerp(b[1] as Color, (t - float(a[0])) / (float(b[0]) - float(a[0])))
	return stops.back()[1]


## Brown (dry) to blue (wet) ramp for humidity.
static func humidity_color(h: float) -> Color:
	return Color("#c89a4a").lerp(Color("#2a7ae0"), clampf(h / 100.0, 0.0, 1.0))


## "12 °C" with a sign for frost.
static func format_temp(t: float) -> String:
	return "%d °C" % roundi(t)
