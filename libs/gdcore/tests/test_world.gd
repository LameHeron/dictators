extends TestCase


func test_found_city_claims_tiles_and_works_one() -> void:
	var w: World = TestHelpers.flat_world()
	var s: Unit = w.create_unit("settlers", 0, Vector2i(5, 5))
	var c: City = w.found_city(s.id)
	check(c != null, "city founded")
	if c == null:
		return
	check_eq(c.size, 1, "size 1")
	check(c.has_building(w.palace_id()), "first city gets the palace")
	check_eq(w.owner_at(Vector2i(6, 5)), 0, "neighbor tile claimed")
	check_eq(c.worked.size(), 1, "one citizen works a tile")
	check(w.unit(s.id) == null, "settler consumed")
	var s2: Unit = w.create_unit("settlers", 0, Vector2i(6, 5))
	check(not w.can_found_city(s2), "too close to another city")


func test_movement_costs_and_roads() -> void:
	var w: World = TestHelpers.flat_world()
	w.map.set_terrain(Vector2i(6, 5), "hills")
	var u: Unit = w.create_unit("warriors", 0, Vector2i(5, 5))
	check_eq(w.step_cost(u, Vector2i(5, 5), Vector2i(6, 5)), 2 * Unit.MP, "hills cost 2 moves")
	w.map.set_improvement(Vector2i(5, 5), "road", "road")
	w.map.set_improvement(Vector2i(4, 5), "road", "road")
	check_eq(w.step_cost(u, Vector2i(5, 5), Vector2i(4, 5)), Unit.MP / 3, "road costs 1/3")
	check_eq(w.move_unit(u.id, Vector2i(4, 5)), "moved", "move along road")
	check_eq(u.moves_left, Unit.MP * 2 / 3, "2/3 left")
	check_eq(w.move_unit(u.id, Vector2i(9, 9)), "invalid", "not adjacent")


func test_land_unit_cannot_enter_water() -> void:
	var w: World = TestHelpers.flat_world()
	w.map.set_terrain(Vector2i(6, 5), "ocean")
	var u: Unit = w.create_unit("warriors", 0, Vector2i(5, 5))
	check_eq(w.move_unit(u.id, Vector2i(6, 5)), "blocked", "water blocks land units")


func test_ship_carries_land_unit() -> void:
	var w: World = TestHelpers.flat_world()
	for c: Vector2i in [Vector2i(6, 5), Vector2i(7, 5)]:
		w.map.set_terrain(c, "ocean")
	var ship: Unit = w.create_unit("trireme", 0, Vector2i(6, 5))
	var u: Unit = w.create_unit("warriors", 0, Vector2i(5, 5))
	check_eq(w.move_unit(u.id, Vector2i(6, 5)), "moved", "board the ship")
	check_eq(u.transport, ship.id, "aboard")
	check_eq(w.move_unit(ship.id, Vector2i(7, 5)), "moved", "ship sails")
	check_eq(u.cell, Vector2i(7, 5), "cargo moves with the ship")


func test_pathfinder_goes_around_water() -> void:
	var w: World = TestHelpers.flat_world()
	for y: int in range(0, 10):
		w.map.set_terrain(Vector2i(8, y), "ocean")
	var u: Unit = w.create_unit("warriors", 0, Vector2i(6, 5))
	w.player(0).visibility.fill(Player.VIS_EXPLORED)
	var path: Array[Vector2i] = Pathfinder.find(w, u, Vector2i(10, 5))
	check(path.size() > 4, "path found around the lake")
	for c: Vector2i in path:
		check(w.is_land(c), "path stays on land")
	check_eq(path.back(), Vector2i(10, 5), "path ends at the target")


func test_combat_kills_loser_and_needs_war() -> void:
	var w: World = TestHelpers.flat_world()
	var a: Unit = w.create_unit("legion", 0, Vector2i(5, 5))
	var d: Unit = w.create_unit("warriors", 1, Vector2i(6, 5))
	w.meet(0, 1)
	check_eq(w.move_unit(a.id, Vector2i(6, 5)), "blocked", "no attack at peace")
	w.declare_war(0, 1)
	check_eq(w.move_unit(a.id, Vector2i(6, 5)), "attacked", "attack at war")
	check(w.unit(a.id) == null or w.unit(d.id) == null, "one side died")
	check(not (w.unit(a.id) == null and w.unit(d.id) == null), "only one side died")


func test_win_chance_uses_terrain_and_fortification() -> void:
	var w: World = TestHelpers.flat_world()
	var a: Unit = w.create_unit("legion", 0, Vector2i(5, 5))
	var d: Unit = w.create_unit("phalanx", 1, Vector2i(6, 5))
	var open: float = Combat.win_chance(w, a, Vector2i(6, 5))
	d.fortified = true
	var fort: float = Combat.win_chance(w, a, Vector2i(6, 5))
	w.map.set_terrain(Vector2i(6, 5), "hills")
	var hill: float = Combat.win_chance(w, a, Vector2i(6, 5))
	check(open > fort and fort > hill, "fortification and hills help the defender (%f %f %f)" % [open, fort, hill])
	check(absf(open - 4.0 / 6.0) < 0.001, "4 vs 2 = 2/3")


func test_capture_empty_city() -> void:
	var w: World = TestHelpers.flat_world()
	var s: Unit = w.create_unit("settlers", 1, Vector2i(10, 5))
	var c: City = w.found_city(s.id)
	c.size = 3
	var a: Unit = w.create_unit("warriors", 0, Vector2i(9, 5))
	w.meet(0, 1)
	w.declare_war(0, 1)
	check_eq(w.move_unit(a.id, Vector2i(10, 5)), "captured", "captured")
	check_eq(c.owner, 0, "new owner")
	check_eq(c.size, 2, "city shrinks")


func test_city_grows_and_produces() -> void:
	var w: World = TestHelpers.flat_world()
	var s: Unit = w.create_unit("settlers", 0, Vector2i(5, 5))
	var c: City = w.found_city(s.id)
	w.set_production(c.id, "unit", "warriors")
	var units_before: int = w.units_of(0).size()
	for i: int in 12:
		w._end_player_turn(0)
	check(c.size >= 2, "city grew (size %d)" % c.size)
	check(w.units_of(0).size() > units_before, "warriors built")
	check_eq(w.units_of(0)[0].home_city, c.id, "unit supported by the city")


func test_research_completes() -> void:
	var w: World = TestHelpers.flat_world()
	var s: Unit = w.create_unit("settlers", 0, Vector2i(5, 5))
	w.found_city(s.id)
	check(w.set_research(0, "bronze_working"), "research set")
	check(not w.set_research(0, "iron_working"), "prerequisites required")
	w.player(0).research_progress = w.tech_cost("bronze_working")
	w._end_player_turn(0)
	check(w.player(0).knows("bronze_working"), "tech learned")


func test_district_placement_and_yields() -> void:
	var w: World = TestHelpers.flat_world()
	var s: Unit = w.create_unit("settlers", 0, Vector2i(5, 5))
	var c: City = w.found_city(s.id)
	w.player(0).techs["writing"] = true
	var sites: Array[Vector2i] = w.district_sites(c, "campus")
	check(sites.size() > 0, "campus sites available")
	var cell: Vector2i = sites[0]
	w.map.set_terrain(Hex.neighbor(cell, 0), "mountains")
	check(w.set_production(c.id, "district", "campus", cell), "campus queued")
	c.shields = 999
	w._end_player_turn(0)
	check_eq(w.district_id_at(cell), "campus", "campus placed")
	var dy: Dictionary = Economy.district_yields(w, c, cell, "campus")
	check(int(dy["yields"].get("science", 0)) >= 3, "base 2 + mountain adjacency")
	var slots: Dictionary = Economy.specialist_slots(w, c)
	check_eq(int(slots["scientist"]), 1, "campus gives a scientist slot")
	check(w.change_specialist(c.id, "scientist", 1), "assign scientist")
	var rep: Dictionary = Economy.compute(w, c)
	check(int(rep["totals"]["science"]) >= 6, "scientist adds science")


func test_buildings_by_district() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	var p: Player = w.player(0)
	for t: String in ["pottery", "ceremonial_burial", "currency", "bronze_working", "warrior_code", "electronics", "steel", "sanitation"]:
		p.techs[t] = true
	# Granary, monument and temple stand in the city center: no district needed.
	for b: String in ["granary", "monument", "temple"]:
		check_eq(str(w.data.find("buildings", b).get("district", "")), "city_center", "%s in the city center" % b)
		check(w.can_produce(c, "building", b), "%s buildable without a district" % b)
	# Specialized buildings wait for their district.
	var expect: Dictionary = {"marketplace": "commercial", "stock_exchange": "commercial", "shopping_mall": "commercial",
		"research_lab": "campus", "monastery": "holy_site", "cinema": "theater", "arsenal": "encampment",
		"military_academy": "encampment", "apartment_block": "residential", "park": "residential", "arcology": "residential"}
	for b2: String in expect:
		check_eq(str(w.data.find("buildings", b2).get("district", "")), str(expect[b2]), "%s district" % b2)
	check(not w.can_produce(c, "building", "marketplace"), "no market without a commercial hub")
	check(not w.can_produce(c, "building", "cinema"), "no cinema without a theater square")
	check(not w.can_produce(c, "building", "apartment_block"), "no apartments without a residential quarter")
	for did: String in ["commercial", "theater", "residential"]:
		p.techs[str(w.data.find("districts", did).get("requires_tech", ""))] = true
		var site: Vector2i = w.district_sites(c, did)[0]
		check(w.set_production(c.id, "district", did, site), "%s queued" % did)
		c.shields = 999
		w._end_player_turn(0)
		check(c.has_district(did), "%s built" % did)
	check(w.can_produce(c, "building", "marketplace"), "market in the commercial hub")
	check(w.can_produce(c, "building", "cinema"), "cinema in the theater square")
	check(w.can_produce(c, "building", "apartment_block"), "apartments in the residential quarter")
	check(w.can_produce(c, "building", "park"), "park in the residential quarter")

func test_government_change_goes_through_anarchy() -> void:
	var w: World = TestHelpers.flat_world()
	var p: Player = w.player(0)
	p.techs["monarchy"] = true
	check(w.change_government(0, "monarchy"), "revolution")
	check_eq(p.government, "anarchy", "anarchy first")
	for i: int in 3:
		w._begin_player_turn(0)
	check_eq(p.government, "monarchy", "monarchy after anarchy")


func test_despotism_penalty() -> void:
	var w: World = TestHelpers.flat_world()
	w.map.set_resource(Vector2i(6, 5), "wheat")
	var p: Player = w.player(0)
	p.discovered[Vector2i(6, 5)] = true
	var despot: Array[Dictionary] = Modifiers.player_effects(w, p)
	check_eq(Economy.tile_yields(w, Vector2i(6, 5), p, despot)["food"], 3, "4 food -> 3 under despotism")
	p.government = "monarchy"
	check_eq(Economy.tile_yields(w, Vector2i(6, 5), p, Modifiers.player_effects(w, p))["food"], 4, "no penalty under monarchy")


func test_religion_founding_and_spread() -> void:
	var w: World = TestHelpers.flat_world(30, 14)
	var c1: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	var c2: City = w.found_city(w.create_unit("settlers", 1, Vector2i(9, 5)).id)
	var site: Vector2i = w.district_sites(c1, "holy_site")[0]
	c1.districts[site] = "holy_site"
	w._district_cells[site] = c1.id
	w.player(0).faith = 100
	check(w.can_found_religion(0), "can found")
	check(w.found_religion(0, "tithe", "choral_music"), "founded")
	for i: int in 20:
		w._spread_religions()
	check_eq(c2.religion, w.player(0).religion, "spread to the neighbor city")


func test_save_and_load_roundtrip() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	w.create_unit("warriors", 0, Vector2i(6, 6)).veteran = true
	w.set_production(c.id, "unit", "warriors")
	w.player(0).gold = 77
	var copy: World = World.from_dict(w.data, JSON.parse_string(JSON.stringify(w.to_dict())))
	check(copy != null, "loaded")
	check_eq(copy.cities.size(), 1, "cities")
	check_eq(copy.units.size(), w.units.size(), "units")
	check_eq(copy.player(0).gold, 77, "gold")
	check_eq(copy.city_at(Vector2i(5, 5)).production["id"], "warriors", "production")
	check_eq(copy.units_at(Vector2i(6, 6))[0].veteran, true, "veteran")
	check_eq(copy.tile_owner, w.tile_owner, "borders")


func test_ai_game_runs_without_errors() -> void:
	var data: GameData = TestHelpers.data()
	var preset: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/build/generators/pangaea.json"))
	var m: HexMap = MapGenerator.generate(data, preset, 3, 50, 32)
	var w := World.new()
	var civs: Array[String] = ["romans", "greeks", "mongols"]
	var humans: Array[bool] = [false, false, false]
	w.setup(data, m, civs, humans, 3)
	w.ai = AIPlayer.new()
	w.start_game()
	for i: int in 80:
		if w.game_over:
			break
		w.end_turn()
	check(w.turn > 40 or w.game_over, "many turns played (turn %d)" % w.turn)
	check(w.cities.size() >= 3, "AI founded cities (%d)" % w.cities.size())
	var techs := 0
	for p: Player in w.players:
		techs += p.techs.size()
	check(techs > 6, "AI researched technologies (%d)" % techs)


func test_reachable_cells_match_moves() -> void:
	var w: World = TestHelpers.flat_world()
	var h: Unit = w.create_unit("horsemen", 0, Vector2i(8, 6))
	var reach: Dictionary = Pathfinder.reachable(w, h, 2)
	var turn1 := 0
	for c: Vector2i in reach:
		if int(reach[c]) == 1:
			turn1 += 1
			check(w.map.distance(h.cell, c) <= 2, "turn-1 cell within 2 steps")
	check_eq(turn1, 18, "2 moves on grassland reach 18 cells")
	check(reach.has(Vector2i(12, 6)), "4 steps away is reachable next turn")
	check_eq(int(reach[Vector2i(12, 6)]), 2, "next turn")
	# Every turn-1 cell is really reachable this turn.
	for c2: Vector2i in reach:
		if int(reach[c2]) != 1:
			continue
		var probe: Unit = w.create_unit("horsemen", 0, h.cell)
		var path: Array[Vector2i] = Pathfinder.find(w, probe, c2)
		for step: Vector2i in path:
			w.move_unit(probe.id, step)
		check_eq(probe.cell, c2, "walked to %s this turn" % c2)
		w.remove_unit(probe.id)
	var water: World = TestHelpers.flat_world()
	water.map.set_terrain(Vector2i(9, 6), "ocean")
	var wa: Unit = water.create_unit("warriors", 0, Vector2i(8, 6))
	check(not Pathfinder.reachable(water, wa, 1).has(Vector2i(9, 6)), "water is not reachable")


func test_research_goal_walks_prerequisites() -> void:
	var w: World = TestHelpers.flat_world()
	w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	var p: Player = w.player(0)
	var path: Array[String] = w.tech_path(0, "iron_working")
	check(path.has("bronze_working") and path.has("warrior_code") and path.back() == "iron_working", "path ends at the goal")
	check(w.set_research_goal(0, "iron_working"), "goal set")
	check(p.research in ["bronze_working", "warrior_code"], "first step is an available prerequisite")
	for i: int in 3:
		p.research_progress = w.tech_cost(p.research)
		w._end_player_turn(0)
	check(p.knows("iron_working"), "goal reached step by step")
	check_eq(p.research_goal, "", "goal cleared")
