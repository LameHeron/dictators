extends TestCase
## Hidden, finite deposits: rolling within bounds, discovery, survey, extraction
## technologies, depletion and saves.


func _world_with(rid: String, terrain: String, depth: int, amount: int) -> World:
	var w: World = TestHelpers.flat_world()
	var cell := Vector2i(6, 5)
	w.map.set_terrain(cell, terrain)
	w.map.set_resource(cell, rid)
	w.map.deposits[cell] = {"depth": depth, "amount": amount}
	return w


func test_rolled_deposits_stay_within_bounds() -> void:
	var data: GameData = TestHelpers.data()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for rid: String in ["iron", "gold", "coal", "stone", "horses"]:
		var dep: Dictionary = data.find("resources", rid)["deposit"]
		for terrain: String in (data.find("resources", rid)["terrain"] as Array):
			for abundance: int in [50, 100, 200]:
				for i: int in 40:
					var d: Dictionary = Deposits.roll(data, rid, terrain, abundance, [50, 100, 200], rng)
					check(int(d["depth"]) >= int(dep["depth"]["min"]) and int(d["depth"]) <= int(dep["depth"]["max"]), "%s depth in bounds" % rid)
					if bool(dep["renewable"]):
						check_eq(int(d["amount"]), -1, "%s is renewable" % rid)
					else:
						check(int(d["amount"]) >= int(dep["amount"]["min"]) and int(d["amount"]) <= int(dep["amount"]["max"]), "%s amount in bounds" % rid)


func test_mountains_push_deposits_deeper() -> void:
	var data: GameData = TestHelpers.data()
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	var hills := 0
	var mountains := 0
	for i: int in 300:
		hills += int(Deposits.roll(data, "iron", "hills", 100, [100, 100, 100], rng)["depth"])
		mountains += int(Deposits.roll(data, "iron", "mountains", 100, [100, 100, 100], rng)["depth"])
	check(mountains > hills, "average depth is higher in mountains (%d vs %d)" % [mountains, hills])


func test_surface_deposit_found_on_sight() -> void:
	var w: World = _world_with("horses", "plains", 0, -1)
	check(not Deposits.is_discovered(w, 0, Vector2i(6, 5)), "not seen yet")
	w.create_unit("warriors", 0, Vector2i(6, 4))
	w.update_visibility(0)
	check(Deposits.is_discovered(w, 0, Vector2i(6, 5)), "seen by a unit")
	check(not Deposits.is_discovered(w, 1, Vector2i(6, 5)), "other players do not know it")


func test_shallow_needs_workers_deep_needs_geologists() -> void:
	var w: World = _world_with("iron", "hills", 1, 100)
	var cell := Vector2i(6, 5)
	w.create_unit("warriors", 0, Vector2i(6, 4))
	w.update_visibility(0)
	check(not Deposits.is_discovered(w, 0, cell), "a warrior does not see shallow iron")
	var wk: Unit = w.create_unit("workers", 0, Vector2i(6, 4))
	check(w.can_survey(wk), "workers can survey")
	check_eq(w.survey(wk.id).size(), 1, "workers find it")
	check(Deposits.is_discovered(w, 0, cell), "discovered")
	check_eq(wk.moves_left, 0, "survey ends the turn")
	var w2: World = _world_with("iron", "hills", 2, 100)
	var wk2: Unit = w2.create_unit("workers", 0, Vector2i(6, 4))
	w2.survey(wk2.id)
	check(not Deposits.is_discovered(w2, 0, cell), "workers miss deep iron")
	var geo: Unit = w2.create_unit("geologist", 0, Vector2i(6, 3))
	w2.survey(geo.id)
	check(Deposits.is_discovered(w2, 0, cell), "a geologist finds deep iron two tiles away")


func test_extraction_needs_technology() -> void:
	var w: World = _world_with("iron", "hills", 2, 100)
	var cell := Vector2i(6, 5)
	var p: Player = w.player(0)
	p.discovered[cell] = true
	var effects: Array[Dictionary] = Modifiers.player_effects(w, p)
	var base: int = int(Economy.tile_yields(w, cell, p, effects)["shields"])
	check(Deposits.missing_techs(w, 0, cell).has("mining"), "deep iron needs Mining")
	p.techs["mining"] = true
	var with_tech: int = int(Economy.tile_yields(w, cell, p, effects)["shields"])
	check_eq(with_tech, base, "deep iron also needs a deep quarry")
	w.map.set_improvement(cell, "land", "deep_quarry")
	p.techs.erase("mining")
	var quarry_only: int = int(Economy.tile_yields(w, cell, p, effects)["shields"])
	p.techs["mining"] = true
	var with_quarry: int = int(Economy.tile_yields(w, cell, p, effects)["shields"])
	check(quarry_only > base, "the quarry itself adds shields")
	check(with_quarry > quarry_only, "Mining and a quarry unlock the iron bonus")
	var m: World = _world_with("gold", "mountains", 0, 50)
	m.player(0).discovered[cell] = true
	check(Deposits.missing_techs(m, 0, cell).has("mining"), "anything in mountains needs Mining")


func test_depletion_removes_the_resource() -> void:
	var w: World = _world_with("iron", "hills", 0, 3)
	var cell := Vector2i(6, 5)
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	w.player(0).discovered[cell] = true
	w.player(0).techs["bronze_working"] = true
	c.worked = [cell]
	c.auto_assign = false
	for i: int in 3:
		w._end_player_turn(0)
		c.worked = [cell]
	check_eq(w.map.resource_at(cell), "", "iron is gone after 3 turns")
	var renewable: World = _world_with("horses", "plains", 0, -1)
	var c2: City = renewable.found_city(renewable.create_unit("settlers", 0, Vector2i(5, 5)).id)
	renewable.player(0).discovered[cell] = true
	c2.worked = [cell]
	c2.auto_assign = false
	for i2: int in 5:
		renewable._end_player_turn(0)
		c2.worked = [cell]
	check_eq(renewable.map.resource_at(cell), "horses", "horses never run out")


func test_deposits_survive_save_and_load() -> void:
	var w: World = _world_with("gold", "hills", 1, 77)
	w.player(0).discovered[Vector2i(6, 5)] = true
	var copy: World = World.from_dict(w.data, JSON.parse_string(JSON.stringify(w.to_dict())))
	check_eq(Deposits.depth_of(copy, Vector2i(6, 5)), 1, "depth saved")
	check_eq(Deposits.amount_of(copy, Vector2i(6, 5)), 77, "amount saved")
	check(Deposits.is_discovered(copy, 0, Vector2i(6, 5)), "discovery saved")


func test_very_deep_needs_geologists_and_seismology() -> void:
	var w: World = _world_with("oil", "plains", 3, 200)
	var cell := Vector2i(6, 5)
	var wk: Unit = w.create_unit("workers", 0, Vector2i(6, 4))
	w.survey(wk.id)
	var en: Unit = w.create_unit("engineers", 0, Vector2i(6, 4))
	w.survey(en.id)
	check(not Deposits.is_discovered(w, 0, cell), "workers and engineers only probe shallow ground")
	check_eq(int(w.player(0).surveyed.get(cell, -1)), 1, "surveyed to depth 1")
	var geo: Unit = w.create_unit("geologist", 0, Vector2i(6, 3))
	w.survey(geo.id)
	check(Deposits.is_discovered(w, 0, cell), "a geologist finds very deep oil")
	check_eq(int(w.player(0).surveyed.get(cell, -1)), 3, "surveyed to the very deep layer")
	w.player(0).techs["refining"] = true
	check(Deposits.missing_techs(w, 0, cell).has("seismology"), "very deep oil needs Seismology")
	w.player(0).techs["seismology"] = true
	check(Deposits.missing_techs(w, 0, cell).is_empty(), "extractable with Seismology")


func test_built_geologist_surveys_on_its_own() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	w.player(0).techs["geology"] = true
	check(w.can_produce(c, "unit", "geologist"), "geology unlocks geologists")
	w.set_production(c.id, "unit", "geologist")
	c.shields = Economy.cost_of(w, "unit", "geologist")
	w._end_player_turn(0)
	var geo: Unit = null
	for u: Unit in w.units_of(0):
		if u.type == "geologist":
			geo = u
	check(geo != null, "the city built a geologist")
	if geo != null:
		check_eq(geo.activity, Automation.SURVEY, "it starts on auto survey")
	var ai: World = TestHelpers.flat_world()
	var c2: City = ai.found_city(ai.create_unit("settlers", 1, Vector2i(14, 8)).id)
	ai.player(1).techs["geology"] = true
	ai.set_production(c2.id, "unit", "geologist")
	c2.shields = Economy.cost_of(ai, "unit", "geologist")
	ai._end_player_turn(1)
	for u2: Unit in ai.units_of(1):
		if u2.type == "geologist":
			check(u2.activity != Automation.SURVEY, "AI geologists are driven by the AI")
