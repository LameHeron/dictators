extends TestCase
## Power plants on tiles and the power-line grid.


func _setup() -> Array:
	var w: World = TestHelpers.flat_world(30, 14)
	var a: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var b: City = w.found_city(w.create_unit("settlers", 0, Vector2i(14, 6)).id)
	for t: String in ["electricity", "renewable_energy", "nuclear_power", "nuclear_fission"]:
		w.player(0).techs[t] = true
	return [w, a, b]


func _line(w: World, cells: Array) -> void:
	for c: Vector2i in cells:
		w.map.set_improvement(c, "power_line", "power_line")
	w.pipe_version += 1


func test_solar_shares_the_field_and_costs_a_little_food() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var cell := Vector2i(6, 6)
	var u: Unit = w.create_unit("workers", 0, cell, a.id)
	w.map.set_improvement(cell, "land", "farm")
	var food: int = int(Economy.tile_yields(w, cell, w.player(0), [])["food"])
	check(not w.can_build_improvement(u, "solar_plant"), "solar panels need silicon wafers")
	w.treaties.append({"kind": "resource", "a": 1, "b": 0, "id": "silicon_wafers", "until": 9999})
	check(w.can_build_improvement(u, "solar_plant"), "solar panels on a farm")
	w.map.set_improvement(cell, "power", "solar_plant")
	check_eq(w.map.improvement_at(cell, "land"), "farm", "the farm stays")
	check_eq(int(Economy.tile_yields(w, cell, w.player(0), [])["food"]), food - 1, "-1 food")
	check_eq(PowerGrid.city_power(w, a), 3, "3 energy to the city on whose land it stands")


func test_plant_off_city_land_needs_a_line() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var b: City = s[2]
	var far := Vector2i(9, 6)
	check_eq(w.owner_at(far), -1, "unowned land")
	var u: Unit = w.create_unit("engineers", 0, far, a.id)
	TestHelpers.give_resource(w, a, "uranium")
	w.player(0).gold = 200
	check(w.can_build_improvement(u, "nuclear_station"), "a station outside the borders")
	check(w.start_build(u.id, "nuclear_station"), "started")
	check_eq(w.player(0).gold, 50, "150 gold paid")
	for i: int in 10:
		w._progress_build(u)
	check_eq(w.map.improvement_at(far, "land"), "nuclear_station", "built")
	check_eq(PowerGrid.city_power(w, a) + PowerGrid.city_power(w, b), 0, "off the grid it feeds nobody")
	_line(w, [Vector2i(6, 6), Vector2i(7, 6), Vector2i(8, 6)])
	check_eq(PowerGrid.city_power(w, a), 16, "a line brings 16 energy to the city")
	_line(w, [Vector2i(10, 6), Vector2i(11, 6), Vector2i(12, 6), Vector2i(13, 6)])
	check_eq(PowerGrid.city_power(w, a) + PowerGrid.city_power(w, b), 16, "one grid shares the plant")
	w.cities_of(0)[0].buildings.append("factory")
	check(PowerGrid.city_power(w, b) > 0, "both cities get some")


func test_energy_goes_where_it_is_short() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var b: City = s[2]
	w.map.set_improvement(Vector2i(9, 6), "power", "wind_farm")
	w.plant_owner[Vector2i(9, 6)] = 0
	_line(w, [Vector2i(6, 6), Vector2i(7, 6), Vector2i(8, 6), Vector2i(9, 6), Vector2i(10, 6), Vector2i(11, 6), Vector2i(12, 6), Vector2i(13, 6)])
	var demand_b: int = int(w.base_power(b)[1])
	var demand_a: int = int(w.base_power(a)[1])
	if demand_a == demand_b:
		b.buildings.append("factory")
		w.pipe_version += 1
	var short: City = b if int(w.base_power(b)[1]) > int(w.base_power(a)[1]) else a
	check(PowerGrid.city_power(w, short) >= 2, "the city that needs more gets more")


func test_tidal_plant_by_ship_next_to_shore() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var bay := Vector2i(4, 8)
	var open_sea := Vector2i(4, 12)
	for c: Vector2i in [bay, open_sea, Vector2i(3, 12), Vector2i(5, 12), Vector2i(4, 11), Vector2i(3, 11), Vector2i(4, 13), Vector2i(3, 13), Vector2i(5, 11), Vector2i(5, 13)]:
		w.map.set_terrain(c, "shallow_sea")
	w._init_terrain()
	w.player(0).gold = 100
	var ship: Unit = w.create_unit("pipelayer", 0, bay, a.id)
	check(w.can_build_improvement(ship, "tidal_plant"), "in a bay")
	var ship2: Unit = w.create_unit("pipelayer", 0, open_sea, a.id)
	check(not w.can_build_improvement(ship2, "tidal_plant"), "not in open water")


func test_power_line_can_be_cut_and_is_saved() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	w.map.set_improvement(Vector2i(9, 6), "land", "nuclear_station")
	w.plant_owner[Vector2i(9, 6)] = 0
	_line(w, [Vector2i(6, 6), Vector2i(7, 6), Vector2i(8, 6)])
	check_eq(PowerGrid.city_power(w, a), 16, "linked")
	var w2: World = World.from_dict(w.data, JSON.parse_string(JSON.stringify(w.to_dict())))
	check_eq(PowerGrid.city_power(w2, w2.city(a.id)), 16, "the builder is saved")
	var soldier: Unit = w.create_unit("warriors", 1, Vector2i(7, 6))
	check(Pipelines.can_sabotage(w, soldier), "a soldier can cut a line")
	Pipelines.sabotage(w, soldier.id)
	check_eq(PowerGrid.city_power(w, a), 0, "the city is cut off")
