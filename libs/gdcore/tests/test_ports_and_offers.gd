extends TestCase
## Ships from coastal cities and ports; "No for N turns" on deal offers.


func _world() -> World:
	var w: World = TestHelpers.flat_world(30, 14)
	w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	w.found_city(w.create_unit("settlers", 1, Vector2i(20, 6)).id)
	w.meet(0, 1)
	w.player(0).techs["map_making"] = true
	return w


func test_inland_city_needs_a_port_for_ships() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	check(not w.can_produce(c, "unit", "trireme"), "an inland city without a port cannot build ships")
	var sea := Vector2i(7, 6)
	w.map.set_terrain(sea, "shallow_sea")
	check(not w.can_launch_ships(c), "water two tiles away is not the coast")
	c.districts[sea] = "harbor"
	check(w.can_produce(c, "unit", "trireme"), "a port lets it build ships")
	check_eq(w.unit_spawn_cell(c, "trireme"), sea, "ships are launched from the port")
	check_eq(w.unit_spawn_cell(c, "warriors"), c.cell, "land units appear in the city")


func test_coastal_city_builds_ships_without_a_port() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	w.map.set_terrain(Vector2i(6, 6), "shallow_sea")
	check(w.can_produce(c, "unit", "trireme"), "a city on the sea builds ships")
	check_eq(w.unit_spawn_cell(c, "trireme"), c.cell, "and launches them from the city")


func test_snoozed_offers_stay_away() -> void:
	var w: World = _world()
	var give: Array = [{"kind": "gold", "amount": 10}]
	var get: Array = [{"kind": "open_borders"}]
	Diplomacy.offer_to_human(w, 1, 0, give, get)
	check_eq(w.deal_offers.size(), 1, "an offer waits")
	w.cmd.answer_deal(0, false, true)
	check(w.deal_offers.is_empty(), "declined")
	var turns: int = Diplomacy.snooze_turns(w)
	check_eq(turns, 10, "ten turns by default")
	Diplomacy.offer_to_human(w, 1, 0, give, get)
	check(w.deal_offers.is_empty(), "no new offers while snoozed")
	var saved: World = World.from_dict(w.data, JSON.parse_string(JSON.stringify(w.to_dict())))
	Diplomacy.offer_to_human(saved, 1, 0, give, get)
	check(saved.deal_offers.is_empty(), "the snooze survives a save")
	w.turn += turns
	Diplomacy.offer_to_human(w, 1, 0, give, get)
	check_eq(w.deal_offers.size(), 1, "offers come again after the snooze")


func test_plain_decline_does_not_snooze() -> void:
	var w: World = _world()
	Diplomacy.offer_to_human(w, 1, 0, [{"kind": "gold", "amount": 10}], [{"kind": "open_borders"}])
	w.cmd.answer_deal(0, false)
	Diplomacy.offer_to_human(w, 1, 0, [{"kind": "gold", "amount": 10}], [{"kind": "open_borders"}])
	check_eq(w.deal_offers.size(), 1, "a plain no lets the next offer through")
