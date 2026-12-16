extends TestCase
## Strategic resources, luxuries, trade routes and plantations.


func _two_cities() -> Array:
	var w: World = TestHelpers.flat_world(30, 14)
	var a: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var b: City = w.found_city(w.create_unit("settlers", 0, Vector2i(12, 6)).id)
	var f: City = w.found_city(w.create_unit("settlers", 1, Vector2i(20, 6)).id)
	w.meet(0, 1)
	return [w, a, b, f]


func test_strategic_resources_gate_units() -> void:
	var set: Array = _two_cities()
	var w: World = set[0]
	var a: City = set[1]
	w.player(0).techs["horseback_riding"] = true
	check(not w.can_produce(a, "unit", "horsemen"), "no horses, no horsemen")
	TestHelpers.give_resource(w, a, "horses")
	check(w.can_produce(a, "unit", "horsemen"), "horses on our land")
	check(Trade.has_resource(w, 0, "horses"), "held")


func test_luxuries_make_people_content() -> void:
	var set: Array = _two_cities()
	var w: World = set[0]
	var a: City = set[1]
	check_eq(Trade.luxury_content(w, 0), 0, "none yet")
	TestHelpers.give_resource(w, a, "gems")
	TestHelpers.give_resource(w, a, "silk")
	check_eq(Trade.luxury_count(w, 0), 2, "two kinds")
	check_eq(Trade.luxury_content(w, 0), 2, "+2 content")


func test_trade_route_pays_both_cities() -> void:
	var set: Array = _two_cities()
	var w: World = set[0]
	var a: City = set[1]
	var f: City = set[3]
	var u: Unit = w.create_unit("caravan", 0, a.cell, a.id)
	check_eq(Trade.route_problem(w, u), "trade_home", "not from home")
	u.cell = f.cell
	w._unit_cells.clear()
	for k: int in w.units:
		w._index_unit(w.units[k])
	check(Trade.can_open(w, u), "a route to the foreign city")
	var gold_f: int = Trade.city_gold(w, f)
	check(Trade.open_route(w, u.id), "opened")
	check(w.unit(u.id) == null, "the caravan is used up")
	check(Trade.city_gold(w, a) > 0, "home city earns")
	check(Trade.city_gold(w, f) > gold_f, "the destination earns too")
	check(not w.map.improvement_at(Vector2i(10, 6), "road").is_empty(), "a road along the way")
	TestHelpers.give_resource(w, f, "spices")
	check(Trade.imported(w, 0).has("spices"), "foreign luxuries come by the route")
	w.declare_war(0, 1)
	Trade.update_routes(w)
	check(Trade.routes_of(w, 0).is_empty(), "war ends the route")


func test_plantation_needs_climate_seedling_and_ripens() -> void:
	var set: Array = _two_cities()
	var w: World = set[0]
	var a: City = set[1]
	var cell := Vector2i(6, 6)
	w.map.temperature[w.map.index_of(cell)] = 26.0
	w.map.humidity[w.map.index_of(cell)] = 60.0
	LivingMap.refresh(w)
	check(not Trade.can_plant(w, 0, cell, "bananas"), "no seedling")
	var other: Vector2i = TestHelpers.give_resource(w, a, "bananas")
	check(Trade.can_plant(w, 0, cell, "bananas"), "seedling from our own bananas")
	w.map.temperature[w.map.index_of(cell)] = 5.0
	check(not Trade.can_plant(w, 0, cell, "bananas"), "too cold")
	w.map.temperature[w.map.index_of(cell)] = 26.0
	Trade.plant(w, cell, "plantation_bananas")
	check(w.map.resource_at(cell).is_empty(), "not ripe yet")
	for t: int in 6:
		w.turn += 1
		LivingMap.update_all(w)
	check_eq(w.map.resource_at(cell), "bananas", "ripe")
	check(other.x >= 0, "seedling tile existed")
	var y_ok: int = int(Economy.tile_yields(w, cell, w.player(0), []).get("gold", 0))
	w.map.temperature[w.map.index_of(cell)] = 5.0
	var y_cold: int = int(Economy.tile_yields(w, cell, w.player(0), []).get("gold", 0))
	check(y_cold < y_ok or y_ok == 0, "a crop out of its climate yields less")
