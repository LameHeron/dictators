extends TestCase
## Aircraft, submarines, energy and ideologies.


func _world() -> World:
	var w: World = TestHelpers.flat_world(30, 14)
	w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	w.found_city(w.create_unit("settlers", 1, Vector2i(20, 6)).id)
	w.meet(0, 1)
	return w


func test_aircraft_fly_anywhere_but_need_a_base() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	var f: Unit = w.create_unit("fighter", 0, c.cell)
	w.map.set_terrain(Vector2i(6, 6), "mountains")
	check_eq(w.step_cost(f, c.cell, Vector2i(6, 6)), Unit.MP, "terrain does not matter in the air")
	w.ash[Vector2i(6, 6)] = 2
	check_eq(w.step_cost(f, c.cell, Vector2i(6, 6)), -1, "ash closes the sky")
	w.ash.clear()
	f.cell = Vector2i(9, 6)
	w._unit_cells.clear()
	for k: int in w.units:
		w._index_unit(w.units[k])
	f.fuel = 1
	w._air_fuel(0)
	check(w.unit(f.id) == null, "out of fuel away from a base: lost")
	var b: Unit = w.create_unit("bomber", 0, c.cell)
	w._air_fuel(0)
	check(w.unit(b.id) != null, "safe in a city")


func test_ground_units_cannot_hit_aircraft_in_flight() -> void:
	var w: World = _world()
	w.declare_war(0, 1)
	var plane: Unit = w.create_unit("bomber", 1, Vector2i(10, 6))
	var foot: Unit = w.create_unit("warriors", 0, Vector2i(9, 6))
	w.move_unit(foot.id, Vector2i(10, 6))
	check(w.unit(plane.id) != null, "the bomber is untouched by infantry")
	var fighter: Unit = w.create_unit("fighter", 0, Vector2i(11, 6))
	check(Combat.best_defender(w, Vector2i(10, 6), fighter) == plane, "a fighter can engage it")


func test_anti_air_doubles_defense_against_aircraft() -> void:
	var w: World = _world()
	var aa: Unit = w.create_unit("anti_aircraft", 0, Vector2i(9, 6))
	var bomber: Unit = w.create_unit("bomber", 1, Vector2i(10, 6))
	var tank: Unit = w.create_unit("tank", 1, Vector2i(10, 7))
	check(Combat.defense_strength(w, aa, bomber) > Combat.defense_strength(w, aa, tank) * 1.9, "AA guns stop planes")


func test_submarines_hide() -> void:
	var w: World = _world()
	for x: int in range(10, 16):
		w.map.set_terrain(Vector2i(x, 3), "ocean")
	var sub: Unit = w.create_unit("submarine", 1, Vector2i(12, 3))
	check(not w.unit_seen_by(sub, 0), "far away: hidden")
	w.create_unit("trireme", 0, Vector2i(13, 3))
	check(w.unit_seen_by(sub, 0), "right next to it: seen")


func test_energy_powers_factories() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	c.buildings.append("factory")
	check(not w.city_powered(c), "no power plant")
	var base: int = Modifiers.total(Modifiers.city_effects(w, c), "yield_pct", {"yield": "shields"})
	c.buildings.append("coal_power_plant")
	check(w.city_powered(c), "powered")
	check_eq(Modifiers.total(Modifiers.city_effects(w, c), "yield_pct", {"yield": "shields"}), base + 25, "powered factory +25%")


func test_ideologies_need_civics() -> void:
	var w: World = _world()
	check(not w.available_governments(0).has("communism"), "not yet")
	w.player(0).civics["class_struggle"] = true
	check(w.available_governments(0).has("communism"), "after Class Struggle")


func test_cannot_walk_under_enemy_aircraft() -> void:
	var w: World = _world()
	w.declare_war(0, 1)
	w.create_unit("bomber", 1, Vector2i(10, 6))
	var foot: Unit = w.create_unit("warriors", 0, Vector2i(9, 6))
	check_eq(w.move_unit(foot.id, Vector2i(10, 6)), "blocked", "the tile is taken")


func test_hydro_station_on_rivers_and_wind_farms() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	c.border_radius = 2
	w._claim_tiles(c)
	w.player(0).techs["electricity"] = true
	check(w.district_sites(c, "hydro_station").is_empty(), "no river, no hydro station")
	w.map.add_river([[6, 6], [7, 6], [8, 6]])
	check(w.district_sites(c, "hydro_station").has(Vector2i(6, 6)), "on the river")
	c.districts[Vector2i(6, 6)] = "hydro_station"
	check_eq(int(w.city_power(c)[0]), 10, "10 energy")
	w.map.set_improvement(Vector2i(4, 6), "land", "wind_farm")
	check_eq(int(w.city_power(c)[0]), 13, "a wind farm adds 3")


func test_watermill_needs_a_river_city() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	w.player(0).techs["the_wheel"] = true
	check(not w.can_produce(c, "building", "watermill"), "a dry city cannot")
	w.map.add_river([[5, 6], [5, 7]])
	check(w.can_produce(c, "building", "watermill"), "a river city can")
