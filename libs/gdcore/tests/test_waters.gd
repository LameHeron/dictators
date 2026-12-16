extends TestCase
## Lakes, oases, mountain streams and river mouths.


func test_generator_makes_lakes_deltas_and_oases() -> void:
	var preset: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/build/generators/continents.json")) as Dictionary
	var lakes := 0
	var oases := 0
	var deltas := 0
	for seed_: int in [1, 2, 3]:
		var m: HexMap = MapGenerator.generate(TestHelpers.data(), preset, seed_)
		for t: String in m.terrain:
			if t == "lake":
				lakes += 1
			elif t == "oasis":
				oases += 1
		deltas += m.deltas.size()
		for c: Vector2i in m.deltas:
			check(m.mouth_water(c).x >= 0, "a delta sits on a river mouth")
	check(lakes > 0, "lakes appear (%d)" % lakes)
	check(oases > 0, "oases appear (%d)" % oases)
	check(deltas > 0, "deltas appear (%d)" % deltas)


func test_river_sizes_grow_downstream() -> void:
	var m: HexMap = TestHelpers.flat_world().map
	m.add_river([[2, 5], [3, 5], [4, 5], [5, 5]])
	m.add_river([[4, 3], [4, 4], [4, 5]])
	check_eq(m.river_size(Vector2i(2, 5)), 1, "a source")
	check_eq(m.river_size(Vector2i(5, 5)), 6, "everything upstream flows through the mouth")


func test_streams_are_stepped_over() -> void:
	var w: World = TestHelpers.flat_world()
	w.map.add_river([[5, 5], [6, 5], [7, 5], [8, 5]])
	var u: Unit = w.create_unit("warriors", 0, Vector2i(5, 4))
	check(not w.crosses_river(u.cell, Vector2i(5, 5)), "the source cell is a stream")
	check(w.crosses_river(Vector2i(7, 4), Vector2i(7, 5)), "downstream it is a river")


func test_lakes_and_oases_water_farms() -> void:
	var w: World = TestHelpers.flat_world()
	var wk: Unit = w.create_unit("workers", 0, Vector2i(5, 5))
	check(not w.can_build_improvement(wk, "farm"), "no water, no irrigation")
	w.map.set_terrain(Vector2i(6, 5), "oasis")
	check(w.can_build_improvement(wk, "farm"), "an oasis next door waters the farm")
	w.map.set_terrain(Vector2i(6, 5), "grassland")
	w.map.set_terrain(Vector2i(4, 5), "lake")
	check(w.can_build_improvement(wk, "farm"), "so does a lake")


func test_delta_gives_food() -> void:
	var w: World = TestHelpers.flat_world()
	var cell := Vector2i(5, 5)
	w.map.add_river([[4, 5], [5, 5]])
	var before: int = int(Economy.tile_yields(w, cell, w.player(0), [])["food"])
	w.map.deltas[cell] = true
	check_eq(int(Economy.tile_yields(w, cell, w.player(0), [])["food"]), before + 1, "a delta adds food")
	var copy: HexMap = HexMap.new()
	copy.load_dict(w.map.to_dict())
	check(copy.deltas.has(cell), "deltas are saved")


func test_old_oasis_resource_becomes_terrain() -> void:
	var m: HexMap = TestHelpers.flat_world().map
	var d: Dictionary = m.to_dict()
	d["resources"] = [{"x": 3, "y": 3, "id": "oasis"}]
	var m2 := HexMap.new()
	m2.load_dict(d)
	check_eq(m2.terrain_at(Vector2i(3, 3)), "oasis", "migrated to terrain")
	check(not m2.resources.has(Vector2i(3, 3)), "no resource left")


func test_snow_peaks_block_land_units() -> void:
	var w: World = TestHelpers.flat_world()
	w.map.set_terrain(Vector2i(6, 5), "snow_mountains")
	var u: Unit = w.create_unit("warriors", 0, Vector2i(5, 5))
	check_eq(w.step_cost(u, u.cell, Vector2i(6, 5)), -1, "no one climbs the snow peaks")


func test_triremes_avoid_deep_ocean() -> void:
	var w: World = TestHelpers.flat_world()
	for x: int in range(3, 9):
		w.map.set_terrain(Vector2i(x, 5), "shallow_sea")
	w.map.set_terrain(Vector2i(6, 5), "deep_ocean")
	var tr: Unit = w.create_unit("trireme", 0, Vector2i(5, 5))
	check_eq(w.step_cost(tr, tr.cell, Vector2i(6, 5)), -1, "a trireme stays out of the deep ocean")
	check_eq(w.step_cost(tr, tr.cell, Vector2i(4, 5)), Unit.MP, "but sails the shallows")
	var gl: Unit = w.create_unit("galleon", 0, Vector2i(5, 5))
	check_eq(w.step_cost(gl, gl.cell, Vector2i(6, 5)), Unit.MP, "a galleon crosses the deep ocean")


func test_volcano_enriches_neighbors() -> void:
	var w: World = TestHelpers.flat_world()
	var cell := Vector2i(5, 5)
	var before: int = int(Economy.tile_yields(w, cell, w.player(0), [])["food"])
	w.map.set_terrain(Vector2i(6, 5), "volcano")
	check_eq(int(Economy.tile_yields(w, cell, w.player(0), [])["food"]), before + 1, "volcanic ash adds food")


func test_generator_makes_new_terrain() -> void:
	var preset: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/build/generators/continents.json")) as Dictionary
	var seen: Dictionary = {}
	for seed_: int in [1, 2, 3]:
		var m: HexMap = MapGenerator.generate(TestHelpers.data(), preset, seed_)
		for t: String in m.terrain:
			seen[t] = true
	for t2: String in ["shallow_sea", "deep_ocean", "steppe", "taiga", "snow_mountains", "volcano", "canyon", "palm_grove"]:
		check(seen.has(t2), "%s appears on generated maps" % t2)
