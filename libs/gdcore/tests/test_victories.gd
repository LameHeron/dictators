extends TestCase
## Culture, religion, diplomacy and the three-step science victory; the rising sea.


func _world() -> World:
	var w: World = TestHelpers.flat_world(30, 14)
	w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	w.found_city(w.create_unit("settlers", 1, Vector2i(20, 6)).id)
	w.meet(0, 1)
	w.turn = 300
	return w


func test_science_victory_takes_three_projects() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	var p: Player = w.player(0)
	for t: String in ["space_flight", "satellites", "mars_colonization"]:
		p.techs[t] = true
	var site: Array[Vector2i] = w.district_sites(c, "spaceport")
	c.districts[site[0]] = "spaceport"
	check(not w.can_produce(c, "building", "satellite_launch"), "no microchips, no space race")
	TestHelpers.give_made(w, c, "microchips")
	check(not w.can_produce(c, "building", "space_colony"), "Mars needs the Moon first")
	check(not w.can_produce(c, "building", "moon_landing"), "the Moon needs a satellite first")
	check(w.can_produce(c, "building", "satellite_launch"), "step 1")
	for step: String in ["satellite_launch", "moon_landing", "space_colony"]:
		check(w.set_production(c.id, "building", step), "start " + step)
		c.shields = 100000
		w._produce(c, {"shield_surplus": 0}, [])
	check(w.game_over and w.victory == "science" and w.winner == 0, "Mars colony wins")


func test_culture_victory() -> void:
	var w: World = _world()
	w.player(1).culture_total = 1000
	w.player(0).tourism_total = 1100
	w.player(0).era = "atomic"
	Victory.check(w)
	check(w.game_over and w.victory == "culture", "tourism over half the rival culture")


func test_religion_victory() -> void:
	var w: World = _world()
	w.player(0).religion = "rel_romans"
	w.religions["rel_romans"] = {"founder": 0, "beliefs": [], "holy_city": w.cities_of(0)[0].id}
	for c: City in w.cities.values():
		c.religion = "rel_romans"
	Victory.check(w)
	check(w.game_over and w.victory == "religion", "one faith everywhere")


func test_diplomatic_victory() -> void:
	var w: World = _world()
	w.congress = {"founded": 1, "dvp": {"1": 10}}
	Victory.check(w)
	check(w.game_over and w.victory == "diplomacy" and w.winner == 1, "enough congress points")


func test_no_soft_victory_too_early() -> void:
	var w: World = _world()
	w.turn = 20
	w.congress = {"founded": 1, "dvp": {"1": 8}}
	Victory.check(w)
	check(not w.game_over, "not before the minimum turn")


func test_sea_rises_and_barriers_hold() -> void:
	var w: World = TestHelpers.flat_world(30, 14)
	for x: int in 30:
		w.map.set_terrain(Vector2i(x, 0), "ocean")
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 2)).id)
	c.border_radius = 2
	w._claim_tiles(c)
	c.buildings.append("flood_barrier")
	w.warming = 1.2
	w.data.rule("climate_change.flood_pct")
	ClimateChange.update(w)
	check_eq(w.sea_level, 1, "the sea rose a step")
	check_eq(w.map.terrain_at(Vector2i(5, 1)), "grassland", "the barrier kept the city's coast")
	var flooded := 0
	for x2: int in range(12, 30):
		if w.map.terrain_at(Vector2i(x2, 1)) == "shallow_sea":
			flooded += 1
	check(flooded > 0, "unguarded coast went under")
