extends TestCase
## Eras, calendar and game speed, difficulty, unit upgrades and tile climate.


func test_every_tech_and_civic_has_a_known_era() -> void:
	var d: GameData = TestHelpers.data()
	var eras: PackedStringArray = d.ids("eras")
	check_eq(eras.size(), 9, "nine eras")
	var per_era: Dictionary = {}
	for kind: String in ["techs", "civics"]:
		for it: Dictionary in d.all(kind):
			check(eras.has(str(it.get("era", ""))), "%s %s has a known era" % [kind, it["id"]])
			per_era[str(it["era"])] = true
	check_eq(per_era.size(), eras.size(), "every era has techs or civics")


func test_calendar_reaches_2100() -> void:
	var w: World = TestHelpers.flat_world()
	check_eq(w.year_of_turn(1), -4000, "start")
	check_eq(w.max_turns(), 500, "standard length")
	check_eq(w.year_of_turn(500), 2100, "last turn of a standard game")
	w.settings["speed"] = "epic"
	check_eq(w.max_turns(), 750, "epic is longer")
	check(w.year_of_turn(750) >= 2095, "epic also ends near 2100")
	var cost_epic: int = w.tech_cost("alphabet")
	w.settings["speed"] = "quick"
	check(w.tech_cost("alphabet") < cost_epic, "quick games research faster")


func test_entering_an_era() -> void:
	var w: World = TestHelpers.flat_world()
	var p: Player = w.player(0)
	check_eq(p.era, "ancient", "players start in the ancient era")
	var got: Array = []
	w.event.connect(func(kind: String, info: Dictionary) -> void:
		if kind == "era":
			got.append(info["era"]))
	p.techs["feudalism"] = true
	w.update_era(p)
	check_eq(p.era, "medieval", "a medieval tech moves the player on")
	check_eq(got, ["medieval"], "the era event fires once")
	p.techs.erase("feudalism")
	w.update_era(p)
	check_eq(p.era, "medieval", "eras never go back")


func test_difficulty_bonus_for_ai() -> void:
	var w: World = TestHelpers.flat_world()
	w.settings["difficulty"] = "deity"
	var ai: Player = w.player(1)
	ai.human = false
	var eff: Array[Dictionary] = Modifiers.player_effects(w, ai)
	check_eq(Modifiers.total(eff, "yield_pct", {"yield": "science"}), 50, "deity AI gets +50% science")
	w.settings["difficulty"] = "settler"
	var human: Player = w.player(0)
	human.human = true
	check_eq(Modifiers.total(Modifiers.player_effects(w, human), "content", {}), 2, "settler gives humans 2 content")


func test_unit_upgrade() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var u: Unit = w.create_unit("warriors", 0, c.cell)
	check_eq(w.upgrade_target(u), "", "no upgrade without the tech")
	w.player(0).techs["bronze_working"] = true
	check_eq(w.upgrade_target(u), "phalanx", "warriors become phalanx")
	w.player(0).gold = 0
	check(not w.can_upgrade(u), "needs gold")
	w.player(0).gold = 500
	var cost: int = w.upgrade_cost(u)
	check(w.upgrade_unit(u.id), "upgraded in own city")
	check_eq(u.type, "phalanx", "type changed")
	check_eq(w.player(0).gold, 500 - cost, "gold paid")
	check_eq(u.moves_left, 0, "upgrading takes the turn")


func test_climate_is_within_terrain_envelopes() -> void:
	var d: GameData = TestHelpers.data()
	var m: HexMap = MapGenerator.generate(d, {}, 7, 40, 30)
	check(m.has_climate(), "generated maps carry climate")
	var bad := 0
	for i: int in m.size():
		var env: Dictionary = d.find("terrain", m.terrain[i]).get("climate", {})
		var tr: Array = env.get("temp", [])
		if tr.size() == 2 and (m.temperature[i] < float(tr[0]) - 0.01 or m.temperature[i] > float(tr[1]) + 0.01):
			bad += 1
	check_eq(bad, 0, "temperatures fit the terrain")
	# Equator warmer than the poles on average.
	var eq: float = 0.0
	var pole: float = 0.0
	for x: int in 40:
		eq += m.temperature[m.index_of(Vector2i(x, 15))]
		pole += m.temperature[m.index_of(Vector2i(x, 1))]
	check(eq > pole + 100.0, "equator is warmer than the poles")


func test_old_maps_get_climate_and_save_it() -> void:
	var w: World = TestHelpers.flat_world()
	check(w.map.has_climate(), "a map without climate gets one at setup")
	var w2: World = World.from_dict(w.data, w.to_dict())
	check_eq(w2.map.temperature.size(), w.map.size(), "climate survives a save")
	check(absf(w2.map.temperature[10] - w.map.temperature[10]) < 0.11, "same values after load")


func test_cold_cities_grow_slower() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var i: int = w.map.index_of(c.cell)
	w.map.temperature[i] = 10.0
	var box: int = Economy.growth_box(w, c)
	w.map.temperature[i] = -20.0
	check(Economy.growth_box(w, c) > box, "a polar city needs more food to grow")
	check_eq(Climate.zone_id(w, c.cell), "polar", "zone from temperature")


func test_tropical_disease() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	w.map.temperature[w.map.index_of(c.cell)] = 28.0
	c.size = 9
	check_eq(Climate.disease_unhappy(w, c), 1, "big tropical city suffers before medicine")
	w.player(0).techs["medicine"] = true
	check_eq(Climate.disease_unhappy(w, c), 0, "medicine cures it")
