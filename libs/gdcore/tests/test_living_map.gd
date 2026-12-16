extends TestCase
## The living map: soils and fertility, drift, local heat, forests, fires,
## terraforming and volcanoes.


func _desert_world() -> World:
	var w: World = TestHelpers.flat_world(24, 16)
	for c: Vector2i in w.map.cells_in_radius(Vector2i(10, 8), 3):
		var i: int = w.map.index_of(c)
		w.map.terrain[i] = "desert"
		w.map.temperature[i] = 24.0
		w.map.humidity[i] = 12.0
	w.map.changed_all = true
	LivingMap.refresh(w)
	return w


func test_a_fresh_map_is_at_rest() -> void:
	var d: GameData = TestHelpers.data()
	var m: HexMap = MapGenerator.generate(d, {}, 9, 50, 34)
	var w := World.new()
	var civs: Array[String] = ["romans", "greeks"]
	var humans: Array[bool] = [false, false]
	w.setup(d, m, civs, humans, 9)
	for uid: int in w.units.keys():
		w.remove_unit(uid)
	w.map.volcanoes.clear()
	var changes: Array = []
	w.event.connect(func(kind: String, info: Dictionary) -> void:
		if kind == "terrain_changed":
			changes.append(info))
	for t: int in 40:
		LivingMap.update_all(w)
		w.turn += 1
	check(changes.size() <= 3, "an untouched map barely changes in 40 turns (got %d)" % changes.size())


func test_new_water_greens_the_desert() -> void:
	var w: World = _desert_world()
	var cell := Vector2i(10, 8)
	LivingMap.add_water(w, cell, 1.0)
	var turns := 0
	while w.map.terrain_at(cell) == "desert" and turns < 30:
		LivingMap.update_all(w)
		w.turn += 1
		turns += 1
	check(w.map.terrain_at(cell) != "desert", "the desert by new water changes")
	check(turns <= 12, "fast: within 12 turns (took %d)" % turns)
	check_eq(w.map.terrain_at(cell), "steppe", "one step at a time: desert -> steppe")


func test_drift_forecast() -> void:
	var w: World = _desert_world()
	var cell := Vector2i(10, 8)
	check_eq(LivingMap.drift_forecast(w, cell), [], "no drift while the climate fits")
	w.map.humidity[w.map.index_of(cell)] = 45.0
	var f: Array = LivingMap.drift_forecast(w, cell)
	check_eq(f.size(), 2, "a forecast when the climate no longer fits")
	check_eq(f[0], "steppe", "the next step")


func test_clear_and_plant_forest() -> void:
	var w: World = TestHelpers.flat_world()
	var city: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var cell := Vector2i(7, 6)
	LivingMap.change_terrain(w, cell, "forest")
	LivingMap.refresh(w)
	var t0: float = Climate.temperature(w, cell)
	var h0: float = w.map.humidity[w.map.index_of(cell)]
	var shields: int = city.shields
	LivingMap.terraform(w, cell, "clear_forest", 0)
	LivingMap.refresh(w)
	check_eq(w.map.terrain_at(cell), "plains", "a felled forest becomes plains")
	check(city.shields > shields, "the nearest city gets the timber")
	check(Climate.temperature(w, cell) > t0, "the tile gets warmer without the forest")
	check(w.map.humidity[w.map.index_of(cell)] < h0, "and drier")
	LivingMap.terraform(w, cell, "plant_forest", 0)
	check_eq(w.map.improvement_at(cell, "land"), "saplings", "saplings planted")
	for t: int in 13:
		w.turn += 1
		LivingMap.update_all(w)
	check(w.map.terrain_at(cell) in LivingMap.WILD_FORESTS, "saplings grew into a forest")


func test_forests_cool_and_massifs_more() -> void:
	var w: World = TestHelpers.flat_world(24, 16)
	var cell := Vector2i(10, 8)
	LivingMap.change_terrain(w, cell, "forest")
	LivingMap.refresh(w)
	var lone: float = w.local_temp[w.map.index_of(cell)]
	check(lone < 0.0, "a forest cools its tile")
	for c: Vector2i in w.map.cells_in_radius(cell, 2):
		LivingMap.change_terrain(w, c, "forest")
	LivingMap.refresh(w)
	check(w.local_temp[w.map.index_of(cell)] < lone - 0.4, "a forest massif cools more")


func test_cities_heat_their_land() -> void:
	var w: World = TestHelpers.flat_world()
	var city: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	city.size = 10
	LivingMap.refresh(w)
	var small: float = w.local_temp[w.map.index_of(city.cell)]
	check(small > 0.9, "a size 10 city makes an island of heat")
	w.player(0).techs["industrialization"] = true
	LivingMap.refresh(w)
	check(w.local_temp[w.map.index_of(city.cell)] > small * 1.9, "industry doubles it")
	var parts: Array = LivingMap.temp_breakdown(w, city.cell)
	check_eq(parts[0][0], "base", "the breakdown starts with the base climate")
	check_eq(parts[1][0], "city", "then the city")


func test_farming_wears_out_the_soil() -> void:
	var w: World = TestHelpers.flat_world()
	var city: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var cell: Vector2i = city.worked[0] if not city.worked.is_empty() else Vector2i(6, 6)
	if not city.worked.has(cell):
		city.worked.append(cell)
	w.map.set_improvement(cell, "land", "farm")
	var i: int = w.map.index_of(cell)
	w.map.fertility[i] = 50.0
	for t: int in 20:
		LivingMap.update_all(w)
	check(w.map.fertility[i] < 48.0, "a worked farm loses fertility")
	w.player(0).techs["chemistry"] = true
	var before: float = w.map.fertility[i]
	for t2: int in 10:
		LivingMap.update_all(w)
	check(w.map.fertility[i] > before, "fertilizers bring it back")
	w.map.fertility[i] = 90.0
	var y_rich: int = int(Economy.tile_yields(w, cell, w.player(0), []).get("food", 0))
	w.map.fertility[i] = 50.0
	var y_mid: int = int(Economy.tile_yields(w, cell, w.player(0), []).get("food", 0))
	w.map.fertility[i] = 5.0
	var y_poor: int = int(Economy.tile_yields(w, cell, w.player(0), []).get("food", 0))
	check_eq(y_rich, y_mid + 1, "rich soil +1 food")
	check_eq(y_poor, y_mid - 1, "exhausted soil -1 food")


func test_strong_eruption_lava_then_fertile_land() -> void:
	var w: World = TestHelpers.flat_world(24, 16)
	var v := Vector2i(10, 8)
	LivingMap.change_terrain(w, v, "volcano")
	w.map.volcanoes[v] = {"freq": 0.0, "power": 3}
	Volcanoes.erupt(w, v, true)
	var lava: Array[Vector2i] = []
	for c: Vector2i in w.map.cells_in_radius(v, 5):
		if w.map.terrain_at(c) == "lava":
			lava.append(c)
	check(not lava.is_empty(), "lava flowed")
	check(not w.ash.is_empty(), "an ash cloud rose")
	for t: int in 6:
		w.turn += 1
		LivingMap.update_all(w)
	check_eq(w.map.terrain_at(lava[0]), "basalt", "lava cooled into a lava field")
	w.turn += 45
	LivingMap.update_all(w)
	check(w.map.terrain_at(lava[0]) != "basalt", "the field weathered into land")
	check_eq(w.map.soil[w.map.index_of(lava[0])], "volcanic", "volcanic soil")
	check(w.map.fertility[w.map.index_of(lava[0])] >= 95.0, "very fertile")


func test_rumble_comes_before_a_strong_eruption() -> void:
	var w: World = TestHelpers.flat_world(24, 16)
	var v := Vector2i(10, 8)
	LivingMap.change_terrain(w, v, "volcano")
	w.map.volcanoes[v] = {"freq": 100.0, "power": 3}
	var kinds: Array = []
	w.event.connect(func(kind: String, info: Dictionary) -> void:
		if kind == "volcano":
			kinds.append(info["kind"]))
	for t: int in 40:
		Volcanoes.update_all(w)
		if kinds.has("strong"):
			break
	check(kinds.has("rumble"), "it rumbles")
	if kinds.has("strong"):
		check(kinds.find("rumble") < kinds.find("strong"), "rumbling comes first")


func test_underwater_volcano_raises_an_island() -> void:
	var raised := false
	for k: int in 20:
		var w: World = TestHelpers.flat_world(24, 16)
		var v := Vector2i(10, 8)
		for c: Vector2i in w.map.cells_in_radius(v, 2):
			w.map.set_terrain(c, "shallow_sea")
		w.map.volcanoes[v] = {"freq": 0.0, "power": 3}
		w.rng.seed = k + 1
		Volcanoes.erupt(w, v, true)
		if w.map.terrain_at(v) == "volcano":
			raised = true
			break
	check(raised, "a strong eruption in shallow water builds a volcanic island")


func test_canal_and_dam() -> void:
	var w: World = TestHelpers.flat_world(24, 16)
	w.map.add_river([[8, 8], [9, 8], [10, 8], [11, 8]])
	var cell := Vector2i(9, 9)
	check(LivingMap.can_terraform(w, cell, "canal"), "a canal next to the river")
	LivingMap.terraform(w, cell, "canal", 0)
	check(w.map.has_river(cell), "the canal carries water")
	check(LivingMap.can_terraform(w, Vector2i(10, 8), "dam"), "a dam on the river")
	LivingMap.terraform(w, Vector2i(10, 8), "dam", 0)
	check_eq(w.map.improvement_at(Vector2i(10, 8), "land"), "dam_works", "the dam stands")
	check_eq(w.map.terrain_at(Vector2i(9, 8)), "lake", "the land upstream is flooded")


func test_living_state_survives_a_save() -> void:
	var w: World = TestHelpers.flat_world()
	w.timers[Vector2i(3, 3)] = [12, "lava", ""]
	w.ash[Vector2i(4, 4)] = 3
	w.cleared[Vector2i(5, 5)] = true
	w.emissions = 12.5
	w.map.volcanoes[Vector2i(6, 6)] = {"freq": 2.5, "power": 2}
	var w2: World = World.from_dict(w.data, w.to_dict())
	check_eq(w2.timers.get(Vector2i(3, 3), []), [12, "lava", ""], "timers")
	check_eq(int(w2.ash.get(Vector2i(4, 4), 0)), 3, "ash")
	check(w2.cleared.has(Vector2i(5, 5)), "felled forests")
	check(absf(w2.emissions - 12.5) < 0.01, "emissions")
	check_eq(int(w2.map.volcanoes[Vector2i(6, 6)]["power"]), 2, "volcano character")
	check_eq(w2.map.soil.size(), w.map.size(), "soils")
