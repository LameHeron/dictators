extends TestCase
## Attitude, treaties, deals, alliances, open borders and great people.


func _world() -> World:
	var w: World = TestHelpers.flat_world(30, 14)
	w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	w.found_city(w.create_unit("settlers", 1, Vector2i(20, 6)).id)
	w.meet(0, 1)
	w.player(1).human = false
	return w


func test_attitude_has_reasons() -> void:
	var w: World = _world()
	var base: int = Diplomacy.attitude_value(w, 1, 0)
	Diplomacy.remember(w, 1, 0, "gift", 15, 10)
	check_eq(Diplomacy.attitude_value(w, 1, 0), base + 15, "a gift warms them")
	w.declare_war(0, 1)
	check(Diplomacy.attitude_value(w, 1, 0) < base - 30, "war and its memory hurt")


func test_fair_deal_is_accepted() -> void:
	var w: World = _world()
	w.player(0).gold = 300
	w.player(0).techs["pottery"] = true
	w.player(1).techs.erase("pottery")
	var give: Array = [{"kind": "gold", "amount": 200}]
	var get: Array = [{"kind": "open_borders"}]
	check(Diplomacy.accepts(w, 1, 0, give, get), "gold for open borders")
	check(Diplomacy.propose(w, 0, 1, give, get), "done")
	check(Diplomacy.open_borders(w, 0, 1), "borders open")
	check_eq(w.player(0).gold, 100, "paid")
	check(not Diplomacy.accepts(w, 1, 0, [], [{"kind": "gold", "amount": 400}]), "nothing for something is refused")


func test_open_borders_gate_armies() -> void:
	var w: World = _world()
	var u: Unit = w.create_unit("warriors", 0, Vector2i(17, 6))
	var foreign := Vector2i(18, 6)
	w.tile_owner[w.map.index_of(foreign)] = 1
	check_eq(w.step_cost(u, u.cell, foreign), -1, "no entry in peace without open borders")
	w.treaties.append({"kind": "open_borders", "a": 0, "b": 1, "until": w.turn + 30})
	check(w.step_cost(u, u.cell, foreign) > 0, "open borders let them in")
	var s: Unit = w.create_unit("settlers", 0, Vector2i(17, 7))
	w.treaties.clear()
	check(w.step_cost(s, s.cell, foreign) > 0, "civilians may pass")


func test_allies_join_wars() -> void:
	var w: World = TestHelpers.flat_world(30, 14)
	w.treaties.append({"kind": "alliance", "a": 0, "b": 1, "until": -1})
	check(not w.declare_war(0, 1), "allies cannot fight each other")


func test_great_person_is_born_and_acts() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	var p: Player = w.player(0)
	p.research = "bronze_working"
	p.gp_points["scientist"] = GreatPeople.cost(w, 0, "scientist")
	GreatPeople.update(w, 0)
	var gs: Unit = null
	for u: Unit in w.units_of(0):
		if u.type == "great_scientist":
			gs = u
	check(gs != null, "a great scientist was born")
	check(not gs.title.is_empty(), "has a name")
	check(GreatPeople.cost(w, 0, "scientist") > 100, "the next one costs more")
	var before: int = p.research_progress
	gs.moves_left = Unit.MP
	check(GreatPeople.act(w, gs.id), "breakthrough")
	check(p.research_progress > before, "science added")
	check(w.unit(gs.id) == null, "used up")
	check(c != null, "city")
