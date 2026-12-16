extends TestCase
## Auto exploration and auto survey (core/automation.gd), deep quarries,
## airlift and the industrial warehouse.


func test_scout_explores_until_done() -> void:
	var w: World = TestHelpers.flat_world(30, 20)
	var s: Unit = w.create_unit("scout", 0, Vector2i(3, 3))
	w.update_visibility(0)
	var p: Player = w.player(0)
	var unknown_before := 0
	for b: int in p.visibility:
		if b == Player.VIS_UNKNOWN:
			unknown_before += 1
	check(Automation.start(w, s.id, Automation.EXPLORE), "explore order taken")
	for i: int in 60:
		var u: Unit = w.unit(s.id)
		if u == null or u.activity != Automation.EXPLORE:
			break
		u.moves_left = w.full_moves(u)
		Automation.run(w, 0)
		w.update_visibility(0)
	var unknown_after := 0
	for b2: int in p.visibility:
		if b2 == Player.VIS_UNKNOWN:
			unknown_after += 1
	check(unknown_after < unknown_before / 3, "most of the map explored (%d -> %d)" % [unknown_before, unknown_after])


func test_workers_and_settlers_do_not_explore() -> void:
	var w: World = TestHelpers.flat_world()
	check(not Automation.can_explore(w, w.create_unit("settlers", 0, Vector2i(3, 3))), "settlers stay")
	check(not Automation.can_explore(w, w.create_unit("workers", 0, Vector2i(4, 3))), "workers stay")


func test_geologist_surveys_own_land_automatically() -> void:
	var w: World = TestHelpers.flat_world(30, 20)
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(8, 8)).id)
	var cell := Vector2i(10, 8)
	w.map.set_terrain(cell, "hills")
	w.map.set_resource(cell, "iron")
	w.map.deposits[cell] = {"depth": 2, "amount": 100}
	w.player(0).techs["geology"] = true
	var g: Unit = w.create_unit("geologist", 0, c.cell)
	check(Automation.start(w, g.id, Automation.SURVEY), "auto survey order taken")
	for i: int in 30:
		var u: Unit = w.unit(g.id)
		if u == null or u.activity != Automation.SURVEY:
			break
		u.moves_left = w.full_moves(u)
		u.done = false
		Automation.run(w, 0)
	check(w.player(0).discovered.has(cell), "the deep iron was found")
	check(Deposits.needs_quarry(w, cell), "deep iron needs a quarry")
	check(not Deposits.yields_bonus(w, 0, cell), "no bonus without a quarry")


func test_deep_quarry_only_on_known_deep_deposits() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	var cell := Vector2i(6, 5)
	w.map.set_terrain(cell, "hills")
	w.map.set_resource(cell, "coal")
	w.map.deposits[cell] = {"depth": 2, "amount": 100}
	w.player(0).techs["geology"] = true
	w.player(0).techs["mining"] = true
	var wk: Unit = w.create_unit("workers", 0, cell)
	check(not w.can_build_improvement(wk, "deep_quarry"), "unknown deposit: no quarry")
	w.player(0).discovered[cell] = true
	check(w.can_build_improvement(wk, "deep_quarry"), "known deep coal: quarry allowed")
	var other: Unit = w.create_unit("workers", 0, Vector2i(4, 5))
	check(not w.can_build_improvement(other, "deep_quarry"), "no deposit: no quarry")
	w.map.set_improvement(cell, "land", "deep_quarry")
	check(Deposits.yields_bonus(w, 0, cell), "the quarry extracts deep coal")
	check(Trade.has_resource(w, 0, "coal"), "and the empire holds coal")
	check(c != null, "city")


func test_ai_worker_digs_a_quarry() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 1, Vector2i(14, 8)).id)
	var cell := Vector2i(15, 8)
	w.map.set_terrain(cell, "hills")
	w.map.set_resource(cell, "iron")
	w.map.deposits[cell] = {"depth": 2, "amount": 100}
	var p: Player = w.player(1)
	p.techs["geology"] = true
	p.techs["mining"] = true
	p.discovered[cell] = true
	var wk: Unit = w.create_unit("workers", 1, c.cell)
	var ai := AIPlayer.new()
	ai._move_worker(w, p, wk)
	var u: Unit = w.unit(wk.id)
	for i: int in 3:
		if u.activity == "build":
			break
		u.moves_left = w.full_moves(u)
		ai._move_worker(w, p, u)
	check_eq(u.build_target, "deep_quarry", "AI worker digs a quarry")


func test_airlift_between_airports() -> void:
	var w: World = TestHelpers.flat_world(30, 14)
	var a: City = w.found_city(w.create_unit("settlers", 0, Vector2i(4, 5)).id)
	var b: City = w.found_city(w.create_unit("settlers", 0, Vector2i(20, 5)).id)
	var u: Unit = w.create_unit("warriors", 0, a.cell)
	check(not w.can_airlift(u), "no airports yet")
	a.buildings.append("airport")
	b.buildings.append("airport")
	check(w.can_airlift(u, b.id), "airport to airport")
	check(w.airlift(u.id, b.id), "flown")
	check_eq(u.cell, b.cell, "arrived")
	check_eq(u.moves_left, 0, "ends its move")
	check(not w.can_airlift(u, a.id), "once a turn")


func test_warehouse_doubles_strategic_deposits() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	w.player(0).techs["bronze_working"] = true
	TestHelpers.give_resource(w, c, "iron")
	var before: int = int(Trade.own_resources(w, 0).get("iron", 0))
	c.buildings.append("industrial_warehouse")
	w.turn += 1   # new cache key
	check_eq(int(Trade.own_resources(w, 0).get("iron", 0)), before * 2, "iron counts twice")


func test_military_units_explore_too() -> void:
	var w: World = TestHelpers.flat_world(30, 20)
	var a: Unit = w.create_unit("warriors", 0, Vector2i(3, 3))
	w.update_visibility(0)
	check(Automation.can_explore(w, a), "warriors may explore")
	var start: Vector2i = a.cell
	check(Automation.start(w, a.id, Automation.EXPLORE), "explore order taken")
	check(w.unit(a.id).cell != start, "warriors walked off")


## A world at war where player 1 keeps a city far away, so losing units does not end it.
func _war_world() -> World:
	var w: World = TestHelpers.flat_world(30, 20)
	w.found_city(w.create_unit("settlers", 1, Vector2i(25, 15)).id)
	w.meet(0, 1)
	w.declare_war(0, 1)
	return w


func test_workers_are_captured() -> void:
	var w: World = _war_world()
	var a: Unit = w.create_unit("warriors", 0, Vector2i(9, 5))
	var wk: Unit = w.create_unit("workers", 1, Vector2i(10, 5))
	check(w.can_capture_at(a, Vector2i(10, 5)), "unguarded workers can be captured")
	check_eq(Combat.win_chance(w, a, Vector2i(10, 5)), 1.0, "capture is a sure thing")
	check_eq(w.move_unit(a.id, Vector2i(10, 5)), "captured", "captured")
	check(w.unit(wk.id) == null, "their workers are gone")
	check_eq(w.unit(a.id).cell, Vector2i(10, 5), "captor moved in")
	var mine: Array[String] = []
	for u: Unit in w.units_at(Vector2i(10, 5)):
		check_eq(u.owner, 0, "everything there is ours")
		mine.append(u.type)
	check(mine.has("workers"), "workers joined us")


func test_captured_settlers_become_scout_and_workers() -> void:
	var w: World = _war_world()
	var a: Unit = w.create_unit("warriors", 0, Vector2i(9, 5))
	w.create_unit("settlers", 1, Vector2i(10, 5))
	check_eq(w.move_unit(a.id, Vector2i(10, 5)), "captured", "captured")
	var types: Array[String] = []
	for u: Unit in w.units_at(Vector2i(10, 5)):
		if u.id != a.id:
			types.append(u.type)
			check_eq(u.moves_left, 0, "new units wait a turn")
	types.sort()
	check_eq(types, ["scout", "workers"] as Array[String], "one scout and one workers")
	for u2: Unit in w.units_of(1):
		check(u2.type != "settlers" or u2.cell != Vector2i(10, 5), "their settlers are gone")


func test_guarded_or_peaceful_settlers_are_not_captured() -> void:
	var w: World = _war_world()
	var a: Unit = w.create_unit("warriors", 0, Vector2i(9, 5))
	w.create_unit("settlers", 1, Vector2i(10, 5))
	w.create_unit("phalanx", 1, Vector2i(10, 5))
	check(not w.can_capture_at(a, Vector2i(10, 5)), "an escort must be beaten first")
	check(Combat.win_chance(w, a, Vector2i(10, 5)) < 1.0, "a real fight")
	var w2: World = TestHelpers.flat_world(30, 20)
	w2.meet(0, 1)
	var b: Unit = w2.create_unit("warriors", 0, Vector2i(9, 5))
	w2.create_unit("workers", 1, Vector2i(10, 5))
	check(not w2.can_capture_at(b, Vector2i(10, 5)), "no capture at peace")
	check_eq(w2.move_unit(b.id, Vector2i(10, 5)), "blocked", "blocked at peace")
	var s: Unit = w.create_unit("scout", 0, Vector2i(11, 4))
	check(not w.can_capture_at(s, Vector2i(10, 5)), "unarmed scouts do not capture")
