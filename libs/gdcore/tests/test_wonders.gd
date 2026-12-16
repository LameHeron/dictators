extends TestCase
## Wonders on their own tiles, unique units and civ abilities, natural wonders.


func _city(w: World) -> City:
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(8, 6)).id)
	c.border_radius = 2
	w._claim_tiles(c)
	return c


func test_wonder_needs_and_takes_a_tile() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = _city(w)
	w.player(0).techs["masonry"] = true
	check(w.wonder_sites(c, "pyramids").is_empty(), "no desert, no pyramids")
	for cell0: Vector2i in w.map.cells_in_radius(c.cell, 2):
		w.map.set_terrain(cell0, "desert")
		w.map.temperature[w.map.index_of(cell0)] = 20.0
	LivingMap.refresh(w)
	check(w.needs_tile("building", "pyramids"), "pyramids stand on their own tile")
	var sites: Array[Vector2i] = w.wonder_sites(c, "pyramids")
	check(not sites.is_empty(), "grassland around the city fits")
	check(not sites.has(c.cell), "never the city center")
	check(not w.set_production(c.id, "building", "pyramids"), "a tile is required")
	check(w.set_production(c.id, "building", "pyramids", sites[0]), "placed on a site")
	c.shields = 10000
	w._produce(c, {"shield_surplus": 0}, [])
	check(c.has_building("pyramids"), "built")
	check_eq(w.district_id_at(sites[0]), "wonder", "the tile is taken by the wonder")
	check_eq(c.wonder_tiles.get(sites[0], ""), "pyramids", "and remembers which")
	check(not c.worked.has(sites[0]), "nobody works it")
	var w2: World = World.from_dict(w.data, w.to_dict())
	check_eq(w2.city(c.id).wonder_tiles.get(sites[0], ""), "pyramids", "saved")


func test_wonder_site_rules() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = _city(w)
	check(w.wonder_sites(c, "colossus").is_empty(), "no sea, no Colossus")
	check(w.wonder_sites(c, "oracle").is_empty(), "the Oracle wants hills")
	w.map.set_terrain(Vector2i(9, 6), "hills")
	w.map.temperature[w.map.index_of(Vector2i(9, 6))] = 10.0
	LivingMap.refresh(w)
	check_eq(w.wonder_sites(c, "oracle"), [Vector2i(9, 6)] as Array[Vector2i], "on the hills")
	w.map.temperature[w.map.index_of(Vector2i(9, 6))] = -15.0
	LivingMap.refresh(w)
	check(w.wonder_sites(c, "oracle").is_empty(), "not in the polar cold")
	w.map.set_terrain(Vector2i(9, 6), "mountains")
	w.map.temperature[w.map.index_of(Vector2i(9, 6))] = 25.0
	LivingMap.refresh(w)
	check_eq(w.wonder_sites(c, "machu_picchu"), [Vector2i(9, 6)] as Array[Vector2i], "Machu Picchu only on a mountain")


func test_unique_units_replace_common_ones() -> void:
	var w: World = TestHelpers.flat_world()   # romans and greeks
	var c: City = _city(w)
	w.player(0).techs["iron_working"] = true
	TestHelpers.give_resource(w, c, "iron")
	check(not w.can_produce(c, "unit", "legion"), "Romans do not build the common legion")
	check(w.can_produce(c, "unit", "praetorians"), "they build praetorians")
	check(not w.can_produce(c, "unit", "hoplites"), "nor Greek hoplites")
	check_eq(w.unit_for_civ("phalanx", "greeks"), "hoplites", "Greek phalanx is hoplites")
	var u: Unit = w.create_unit("warriors", 0, c.cell)
	w.player(0).techs["bronze_working"] = true
	check_eq(w.upgrade_target(u), "phalanx", "Roman warriors upgrade to a phalanx")


func test_civ_ability_effects() -> void:
	var w: World = TestHelpers.flat_world()
	var eff: Array[Dictionary] = Modifiers.player_effects(w, w.player(1))   # greeks
	check_eq(Modifiers.total(eff, "yield_pct", {"yield": "culture"}), 15, "Greeks +15% culture")


func test_natural_wonders_are_placed_and_rewarded() -> void:
	var d: GameData = TestHelpers.data()
	var m: HexMap = HexMap.filled(30, 20, "grassland")
	for c: Vector2i in [Vector2i(10, 10), Vector2i(11, 10), Vector2i(12, 10)]:
		m.set_terrain(c, "canyon")
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var cells: Array[Vector2i] = NaturalWonders.place(m, d, d.find("natural_wonders", "grand_canyon"), rng)
	check_eq(cells.size(), 3, "the Grand Canyon takes three canyon tiles")
	var w := World.new()
	var civs: Array[String] = ["romans", "greeks"]
	var humans: Array[bool] = [true, false]
	m.starts = [{"x": 2, "y": 2}, {"x": 27, "y": 17}]
	w.setup(d, m, civs, humans, 5)
	var p: Player = w.player(0)
	var gold: int = p.gold
	var u: Unit = w.create_unit("scout", 0, Vector2i(9, 10))
	w.update_visibility(0)
	check(p.seen_wonders.has("grand_canyon"), "seen")
	check_eq(int(w.wonder_finders["grand_canyon"]), 0, "first finder recorded")
	check_eq(p.gold, gold + 40, "the first finder gets the reward")
	var y: Dictionary = Economy.tile_yields(w, Vector2i(10, 10), p, [])
	check_eq(int(y.get("culture", 0)), 2, "the wonder's own yields")
	check_eq(int(Economy.tile_yields(w, Vector2i(10, 9), p, []).get("science", 0)), 1, "neighbors get science")
	u.cell = Vector2i(9, 10)
	check(not w.can_build_improvement(w.create_unit("workers", 0, Vector2i(10, 10)), "road"), "no improvements on it")


func test_generator_places_natural_wonders() -> void:
	var d: GameData = TestHelpers.data()
	var preset: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/build/generators/continents.json"))
	var m: HexMap = MapGenerator.generate(d, preset, 21, 100, 60)
	var ids: Dictionary = {}
	for c: Vector2i in m.natural_wonders:
		ids[m.natural_wonders[c]] = true
	check(ids.size() >= 4, "a normal map gets several natural wonders (%d)" % ids.size())
