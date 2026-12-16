extends TestCase
## Road types: upgrade chain, move costs, mixed roads, old saves.


func _world_with_worker() -> Array:
	var w: World = TestHelpers.flat_world()
	var wk: Unit = w.create_unit("workers", 0, Vector2i(5, 5))
	return [w, wk]


func test_road_upgrade_chain() -> void:
	var set: Array = _world_with_worker()
	var w: World = set[0]
	var wk: Unit = set[1]
	check(w.can_build_improvement(wk, "road"), "a dirt road needs no tech")
	check(not w.can_build_improvement(wk, "road_stone"), "no stone road without a dirt road")
	w.map.set_improvement(wk.cell, "road", "road")
	check(not w.can_build_improvement(wk, "road_stone"), "stone road needs Construction")
	w.player(0).techs["construction"] = true
	check(w.can_build_improvement(wk, "road_stone"), "stone road over a dirt road")
	check(not w.can_build_improvement(wk, "road"), "no going back to dirt")
	w.player(0).techs["combustion"] = true
	check(not w.can_build_improvement(wk, "road_asphalt"), "asphalt only over stone")
	w.map.set_improvement(wk.cell, "road", "road_stone")
	check(w.can_build_improvement(wk, "road_asphalt"), "asphalt over stone")


func test_road_move_costs() -> void:
	var w: World = TestHelpers.flat_world()
	var u: Unit = w.create_unit("warriors", 0, Vector2i(5, 5))
	var a := Vector2i(5, 5)
	var b := Vector2i(6, 5)
	var expect: Dictionary = {"road": Unit.MP / 3, "road_stone": Unit.MP / 4, "road_asphalt": Unit.MP / 6, "railroad": Unit.MP / 12}
	for rid: String in expect:
		w.map.set_improvement(a, "road", rid)
		w.map.set_improvement(b, "road", rid)
		check_eq(w.step_cost(u, a, b), int(expect[rid]), "%s move cost" % rid)
	w.map.set_improvement(a, "road", "road")
	check_eq(w.step_cost(u, a, b), Unit.MP / 3, "mixed roads move at the slower speed")
	w.map.set_improvement(b, "road", "")
	check_eq(w.step_cost(u, a, b), Unit.MP, "no road on the far side")


func test_city_takes_speed_of_road() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	var u: Unit = w.create_unit("warriors", 0, Vector2i(6, 5))
	w.map.set_improvement(Vector2i(6, 5), "road", "railroad")
	check_eq(w.step_cost(u, Vector2i(6, 5), c.cell), Unit.MP / 12, "rails into a city keep their speed")


func test_old_saves_scale_moves() -> void:
	var u: Unit = Unit.from_dict({"id": 1, "type": "warriors", "owner": 0, "x": 1, "y": 1, "moves_left": 2})
	check_eq(u.moves_left, Unit.MP * 2 / 3, "thirds become twelfths")
	var u2: Unit = Unit.from_dict(u.to_dict())
	check_eq(u2.moves_left, u.moves_left, "new saves keep twelfths")


## A river flowing west to east along row 5: (3,5) -> (4,5) -> ... -> (8,5).
func _river_world() -> World:
	var w: World = TestHelpers.flat_world()
	for x: int in range(3, 9):
		w.map.rivers[Vector2i(x, 5)] = Vector2i(x + 1, 5) if x < 8 else Vector2i(x, 5)
	return w


func test_fording_a_river_costs_extra() -> void:
	var w: World = _river_world()
	var u: Unit = w.create_unit("warriors", 0, Vector2i(5, 4))
	var river := Vector2i(5, 5)
	check(w.crosses_river(u.cell, river), "stepping onto the river from the side crosses it")
	check(not w.crosses_river(Vector2i(5, 5), Vector2i(6, 5)), "moving with the flow does not")
	check_eq(w.step_cost(u, u.cell, river), 2 * Unit.MP, "fording costs one more move")
	check_eq(w.step_cost(u, Vector2i(4, 5), river), Unit.MP, "moving along the river costs the terrain")


func test_bridges_carry_roads_up_to_their_type() -> void:
	var w: World = _river_world()
	var u: Unit = w.create_unit("warriors", 0, Vector2i(5, 4))
	var river := Vector2i(5, 5)
	w.map.set_improvement(u.cell, "road", "railroad")
	w.map.set_improvement(river, "road", "railroad")
	check_eq(w.step_cost(u, u.cell, river), 2 * Unit.MP, "no road bonus over a river without a bridge")
	w.map.set_improvement(river, "bridge", "bridge_wood")
	check_eq(w.step_cost(u, u.cell, river), Unit.MP / 3, "a wooden bridge carries rails at dirt-road speed")
	w.map.set_improvement(river, "bridge", "bridge_stone")
	check_eq(w.step_cost(u, u.cell, river), Unit.MP / 4, "a stone bridge at stone-road speed")
	w.map.set_improvement(river, "bridge", "bridge_steel")
	check_eq(w.step_cost(u, u.cell, river), Unit.MP / 12, "a steel bridge at full rail speed")


func test_building_bridges() -> void:
	var w: World = _river_world()
	var wk: Unit = w.create_unit("workers", 0, Vector2i(5, 5))
	w.player(0).techs["construction"] = true
	check(not w.can_build_improvement(wk, "bridge_wood"), "a bridge needs a road first")
	w.map.set_improvement(wk.cell, "road", "road")
	check(w.can_build_improvement(wk, "bridge_wood"), "wooden bridge with Construction")
	check(not w.can_build_improvement(wk, "bridge_stone"), "stone bridge needs Bridge Building and a wooden one")
	var dry: Unit = w.create_unit("workers", 0, Vector2i(5, 2))
	w.map.set_improvement(dry.cell, "road", "road")
	check(not w.can_build_improvement(dry, "bridge_wood"), "no bridge away from rivers")


func test_heavy_units_stop_after_fording() -> void:
	var w: World = _river_world()
	w.player(0).techs["mathematics"] = true
	var cat: Unit = w.create_unit("catapult", 0, Vector2i(5, 4))
	cat.moves_left = 3 * Unit.MP
	check_eq(w.move_unit(cat.id, Vector2i(5, 5)), "moved", "the catapult fords")
	check_eq(cat.moves_left, 0, "and stops")
