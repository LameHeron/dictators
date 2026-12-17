extends TestCase
## Nuclear weapons, missiles, carriers, projects, tourism and the World Congress.


func _world() -> World:
	var w: World = TestHelpers.flat_world(30, 14)
	w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	w.found_city(w.create_unit("settlers", 1, Vector2i(20, 6)).id)
	w.meet(0, 1)
	w.player(1).human = false
	return w


func test_nukes_need_the_manhattan_project() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	w.player(0).techs["nuclear_fission"] = true
	TestHelpers.give_resource(w, c, "uranium")
	check(not w.can_produce(c, "unit", "nuclear_missile"), "no project yet")
	w.projects_done["manhattan_project"] = 1
	check(w.can_produce(c, "unit", "nuclear_missile"), "anyone's project opens it")
	w.congress["active"] = [{"id": "ban_nukes", "until": w.turn + 10}]
	check(not w.can_produce(c, "unit", "nuclear_missile"), "a congress ban stops it")


func test_nuclear_strike() -> void:
	var w: World = _world()
	w.declare_war(0, 1)
	var target: City = w.cities_of(1)[0]
	target.size = 8
	var defender: Unit = w.create_unit("warriors", 1, target.cell)
	var m: Unit = w.create_unit("nuclear_missile", 0, Vector2i(19, 6))
	var before: int = Diplomacy.attitude_value(w, 1, 0)
	check_eq(w.move_unit(m.id, target.cell), "attacked", "launched")
	check(w.unit(defender.id) == null, "defenders gone")
	check(w.unit(m.id) == null, "the missile is spent")
	check_eq(target.size, 4, "half the city died")
	check(w.fallout.has(target.cell), "fallout")
	check_eq(int(Economy.tile_yields(w, Vector2i(21, 6), w.player(1), []).get("food", 0)), 0, "poisoned land yields nothing")
	check(Diplomacy.attitude_value(w, 1, 0) < before - 30, "the world remembers")


func test_missiles_are_spent() -> void:
	var w: World = _world()
	w.declare_war(0, 1)
	var e: Unit = w.create_unit("warriors", 1, Vector2i(10, 6))
	var cm: Unit = w.create_unit("cruise_missile", 0, Vector2i(9, 6))
	w.move_unit(cm.id, e.cell)
	check(w.unit(cm.id) == null, "a cruise missile strikes once")


func test_carrier_carries_planes() -> void:
	var w: World = _world()
	for x: int in range(8, 14):
		w.map.set_terrain(Vector2i(x, 2), "ocean")
	var ca: Unit = w.create_unit("carrier", 0, Vector2i(9, 2))
	var f: Unit = w.create_unit("fighter", 0, Vector2i(9, 3))
	check_eq(w.move_unit(f.id, Vector2i(9, 2)), "moved", "lands")
	check_eq(f.transport, ca.id, "on board")
	check(w.is_air_base(Vector2i(9, 2), 0), "a carrier is a base")
	w.move_unit(ca.id, Vector2i(10, 2))
	check_eq(f.cell, Vector2i(10, 2), "the plane sails with it")


func test_carrier_takes_only_light_planes() -> void:
	var w: World = _world()
	for x: int in range(8, 14):
		w.map.set_terrain(Vector2i(x, 2), "ocean")
	var ca: Unit = w.create_unit("carrier", 0, Vector2i(9, 2))
	var b: Unit = w.create_unit("bomber", 0, Vector2i(9, 3))
	check_eq(w.move_unit(b.id, Vector2i(9, 2)), "moved", "flies over")
	check_eq(b.transport, -1, "a bomber does not land on a carrier")
	check(not w.is_air_base(Vector2i(9, 2), 0, b), "and is not refuelled there")
	var m: Unit = w.create_unit("cruise_missile", 0, Vector2i(9, 3))
	check_eq(w.move_unit(m.id, Vector2i(9, 2)), "moved", "missile flies in")
	check_eq(m.transport, -1, "missiles go on submarines, not carriers")
	var h: Unit = w.create_unit("helicopter", 0, Vector2i(9, 3))
	check_eq(w.move_unit(h.id, Vector2i(9, 2)), "moved", "helicopter flies in")
	check_eq(h.transport, ca.id, "a helicopter lands on it")


func test_submarine_carries_a_missile() -> void:
	var w: World = _world()
	for x: int in range(8, 14):
		w.map.set_terrain(Vector2i(x, 2), "ocean")
	var sub: Unit = w.create_unit("submarine", 0, Vector2i(9, 2))
	var m: Unit = w.create_unit("cruise_missile", 0, Vector2i(9, 3))
	w.move_unit(m.id, Vector2i(9, 2))
	check_eq(m.transport, sub.id, "the missile is loaded")
	check(w.is_air_base(Vector2i(9, 2), 0, m), "the submarine is its base")
	var m2: Unit = w.create_unit("cruise_missile", 0, Vector2i(9, 3))
	check_eq(w.move_unit(m2.id, Vector2i(9, 2)), "moved", "second missile flies in")
	check_eq(m2.transport, -1, "room for one missile only")
	var f: Unit = w.create_unit("fighter", 0, Vector2i(9, 3))
	check_eq(w.move_unit(f.id, Vector2i(9, 2)), "moved", "fighter flies in")
	check_eq(f.transport, -1, "no planes on a submarine")
	w.move_unit(sub.id, Vector2i(10, 2))
	check_eq(m.cell, Vector2i(10, 2), "the missile sails with it")


func test_kola_borehole_reveals_deposits() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	var cell := Vector2i(6, 6)
	w.map.set_resource(cell, "oil")
	w.map.deposits[cell] = {"depth": 2, "amount": 100}
	check(not w.player(0).discovered.has(cell), "hidden")
	w._on_built(c, w.data.find("buildings", "kola_borehole"))
	check(w.player(0).discovered.has(cell), "revealed")
	check_eq(int(w.map.deposits[cell]["depth"]), 0, "brought to the surface")


func test_tourism_counts_wonders() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	var t0: int = Tourism.per_turn(w, 0)
	c.buildings.append("eiffel_tower")
	check(Tourism.per_turn(w, 0) >= t0 + 4, "the Eiffel Tower draws visitors")
	Tourism.update(w, 0, 10)
	check(w.player(0).tourism_total > 0 and w.player(0).culture_total == 10, "totals kept")


func test_congress_votes() -> void:
	var w: World = _world()
	w.player(0).era = "atomic"
	w.player(1).era = "atomic"
	Congress.update(w)
	check(Congress.founded(w), "founded")
	w.turn += 1
	Congress.update(w)
	check(w.congress.has("session"), "a session opens")
	var items: Array = w.congress["session"]["items"]
	for id: String in items:
		Congress.vote(w, 0, id, true)
		Congress.vote(w, 1, id, true)
	w.turn += 1
	Congress.update(w)
	check(Congress.active(w, str(items[0])), "passed by all")
	check(Congress.points(w, 0) >= 2, "points for voting with the majority")


func test_sam_and_missile_defense() -> void:
	var w: World = _world()
	w.declare_war(0, 1)
	var target: City = w.cities_of(1)[0]
	w.create_unit("sam", 1, Vector2i(24, 6))
	var shot := 0
	for k: int in 20:
		w.rng.seed = k + 7
		w.create_unit("warriors", 1, Vector2i(23, 6))
		var b: Unit = w.create_unit("bomber", 0, Vector2i(22, 6))
		var r: String = w.move_unit(b.id, Vector2i(23, 6))
		if r == "intercepted":
			shot += 1
		for e: Unit in w.units_at(Vector2i(23, 6)):
			w.remove_unit(e.id)
	check(shot >= 4 and shot <= 16, "SAM brings down about half (%d of 20)" % shot)
	target.buildings.append("sdi_shield")
	var m: Unit = w.create_unit("icbm", 0, Vector2i(18, 6))
	w.nuke(m.id, Vector2i(21, 6))
	check(w.fallout.is_empty(), "missile defense stops the nuke")


func test_marines_and_paratroopers() -> void:
	var w: World = _world()
	var c: City = w.cities_of(0)[0]
	var mar: Unit = w.create_unit("marines", 0, Vector2i(9, 6))
	var rif: Unit = w.create_unit("riflemen", 0, Vector2i(9, 7))
	var s0: float = Combat.attack_strength(w, rif)
	rif.transport = 999
	check(Combat.attack_strength(w, rif) < s0 * 0.6, "storming from a ship halves the attack")
	var m0: float = Combat.attack_strength(w, mar)
	mar.transport = 999
	check_eq(Combat.attack_strength(w, mar), m0, "marines keep full strength")
	var p: Unit = w.create_unit("paratroopers", 0, c.cell)
	check(w.can_paradrop(p, Vector2i(12, 6)), "drop 7 tiles away")
	check(not w.can_paradrop(p, Vector2i(14, 6)), "not beyond 8")
	check(w.paradrop(p.id, Vector2i(12, 6)), "dropped")
	check_eq(p.cell, Vector2i(12, 6), "landed")
