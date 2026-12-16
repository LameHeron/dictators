class_name ClimateChange
extends RefCounted
## Global warming (rules.climate_change): emissions warm the planet (see
## LivingMap), terrain drifts with the heat, and at each warming step the sea
## rises and floods low coastal land. Flood barriers keep a city's land dry.


static func update(world: World) -> void:
	var steps: Array = world.data.rule("climate_change.sea_steps", [1.0, 2.0, 3.0])
	if world.sea_level >= steps.size() or world.warming < float(steps[world.sea_level]):
		return
	world.sea_level += 1
	flood(world)


## Floods low coastal land: flat tiles next to the sea, unless a flood barrier
## guards them. City centers stay but lose people.
static func flood(world: World) -> void:
	var map: HexMap = world.map
	var pct: int = world.data.rule_int("climate_change.flood_pct", 35)
	var sea: Array[String] = ["ocean", "shallow_sea", "deep_ocean"]
	var victims: Array[Vector2i] = []
	for i: int in map.size():
		var c: Vector2i = map.cell_of(i)
		if not world.is_land(c) or GameData.int_of(world.data.find("terrain", map.terrain[i]), "elevation") > 0:
			continue
		var coastal := false
		for n: Vector2i in map.neighbors(c):
			var w: Vector2i = map.wrap_cell(n)
			if map.in_bounds(w) and sea.has(map.terrain_at(w)):
				coastal = true
				break
		if not coastal or map.natural_wonders.has(c) or not world.district_id_at(c).is_empty() and world.city_at(c) == null:
			continue
		var owner_city: City = world.city(world.tile_city_id(c))
		if owner_city != null and _protected(world, owner_city):
			continue
		if world.rng.randi_range(1, 100) <= pct:
			victims.append(c)
	var flooded := 0
	for c2: Vector2i in victims:
		var city: City = world.city_at(c2)
		if city != null:
			city.size = maxi(1, city.size - 1)
			world.message(city.owner, "msg_city_flooded", [city.name])
			continue
		for u: Unit in world.units_at(c2):
			if world.domain_of(u) == "land":
				world.remove_unit(u.id)
		for layer: String in map.improvements_at(c2).keys():
			map.set_improvement(c2, layer, "")
		if map.has_river(c2):
			map.remove_river(c2)
		LivingMap.change_terrain(world, c2, "shallow_sea")
		flooded += 1
	world.message(-1, "msg_sea_rose", [world.sea_level, flooded])
	world.record(-1, "hist_sea_rose", [world.sea_level, flooded])
	world.event.emit("sea_rose", {"level": world.sea_level, "flooded": flooded})


static func _protected(world: World, c: City) -> bool:
	for b: String in c.buildings:
		if bool(world.data.find("buildings", b).get("flood_barrier", false)):
			return true
	return false


## Emission factor of a player's buildings (carbon capture), percent.
static func emission_pct(world: World, pid: int) -> int:
	var pct := 100
	for c: City in world.cities_of(pid):
		for b: String in c.buildings:
			pct += GameData.int_of(world.data.find("buildings", b), "emissions_pct")
	return maxi(10, pct)
