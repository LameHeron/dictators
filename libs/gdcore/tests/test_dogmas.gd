extends TestCase
## Religion dogma slots, exclusive beliefs and religious units (core/religion.gd).


## Two players, each with a city; player 0 founds a religion in its holy site.
func _setup() -> Array:
	var w: World = TestHelpers.flat_world(30, 14)
	var c1: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	var c2: City = w.found_city(w.create_unit("settlers", 1, Vector2i(12, 5)).id)
	var site: Vector2i = w.district_sites(c1, "holy_site")[0]
	c1.districts[site] = "holy_site"
	w._district_cells[site] = c1.id
	w.player(0).faith = 1000
	w.meet(0, 1)
	check(w.found_religion(0, "tithe", "choral_music"), "founded")
	return [w, c1, c2]


func test_founding_opens_two_slots() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var rid: String = w.player(0).religion
	check_eq(Religion.open_slots(w, rid), 2, "founder and follower open")
	check_eq(Religion.pending_kind(w, rid), "", "both filled")
	check_eq(str(Religion.next_unlock(w, rid)["kind"]), "worship", "worship opens next")


func test_slot_needs_followers_and_faith() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var c2: City = s[2]
	var rid: String = w.player(0).religion
	var need: int = int(Religion.next_unlock(w, rid)["followers"])
	check(w.religion_followers(rid) < need, "too few followers at first")
	check(not Religion.can_open_slot(w, 0), "slot stays closed")
	c2.religion = rid
	check(w.religion_followers(rid) >= need, "two cities follow now")
	var faith: int = w.player(0).faith
	check(Religion.open_slot(w, 0), "slot opens")
	check_eq(w.player(0).faith, faith - int(w.data.rule("religion.slot_unlock")[0]["faith"]), "faith paid")
	check_eq(Religion.pending_kind(w, rid), "worship", "a worship slot waits")
	check(not Religion.adopt(w, 0, "missionary_zeal"), "an enhancer does not fit a worship slot")
	check(Religion.adopt(w, 0, "pagoda"), "pagoda adopted")
	var effects: Array[Dictionary] = Modifiers.city_effects(w, c2)
	check(Modifiers.total(effects, "content") >= 1, "worship dogma works in following cities")


func test_dogma_is_exclusive() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var c2: City = s[2]
	# Player 1 founds its own religion too.
	var site: Vector2i = w.district_sites(c2, "holy_site")[0]
	c2.districts[site] = "holy_site"
	w._district_cells[site] = c2.id
	w.player(1).faith = 1000
	check(not w.found_religion(1, "tithe", "zeal"), "tithe already taken")
	check(w.found_religion(1, "pilgrimage", "zeal"), "second religion founded")
	var r0: String = w.player(0).religion
	var r1: String = w.player(1).religion
	w.religions[r0]["slots"] = 3
	w.religions[r1]["slots"] = 3
	check(Religion.adopt(w, 0, "stupa"), "first religion takes stupa")
	check(not w.free_beliefs("worship").has("stupa"), "stupa is gone for others")
	check(not Religion.adopt(w, 1, "stupa"), "second religion cannot take stupa")
	check(Religion.adopt(w, 1, "minaret"), "it takes another worship dogma")


func test_enhancer_applies_to_founder() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var rid: String = w.player(0).religion
	w.religions[rid]["beliefs"].append("pagoda")
	w.religions[rid]["slots"] = 4
	check(Religion.adopt(w, 0, "crusade"), "enhancer adopted")
	var pe: Array[Dictionary] = Modifiers.player_effects(w, w.player(0))
	check_eq(Modifiers.total(pe, "unit_strength_pct", {"stat": "attack"}) >= 10, true, "crusade adds attack")


func test_missionary_spreads_and_inquisitor_removes_heresy() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var c1: City = s[1]
	var c2: City = s[2]
	w.player(0).techs["mysticism"] = true
	w.player(1).techs["monotheism"] = true
	check(Religion.can_buy(w, c1.id, "missionary"), "missionary for faith in a city of the faith")
	check(not Religion.can_buy(w, c2.id, "missionary"), "not in a city of no faith")
	var m: Unit = Religion.buy(w, c1.id, "missionary")
	check(m != null and m.charges == 3, "three uses")
	check_eq(m.religion, w.player(0).religion, "carries the state religion")
	w._place_unit(m, Vector2i(11, 5))
	m.moves_left = w.full_moves(m)
	check(Religion.can_spread(w, m), "next to the foreign city")
	# Every use counts: reset the target so each spread has work to do.
	for i: int in 3:
		c2.religion = ""
		c2.pressure.clear()
		m.moves_left = w.full_moves(m)
		check(Religion.spread(w, m.id), "spread %d" % i)
	check(w.unit(m.id) == null, "spent after three spreads")
	c2.pressure.clear()
	var m2: Unit = Religion.buy(w, c1.id, "missionary")
	w._place_unit(m2, Vector2i(11, 5))
	for j: int in 2:
		m2.moves_left = w.full_moves(m2)
		Religion.spread(w, m2.id)
	check_eq(c2.religion, w.player(0).religion, "two spreads convert the foreign city")
	# Player 1 cleans its city with an inquisitor carrying its own faith.
	var site: Vector2i = w.district_sites(c2, "holy_site")[0]
	c2.districts[site] = "holy_site"
	w._district_cells[site] = c2.id
	w.player(1).faith = 1000
	check(w.found_religion(1, "pilgrimage", "zeal"), "player 1 founds")
	var r1: String = w.player(1).religion
	c2.religion = w.player(0).religion
	var inq: Unit = w.create_unit("inquisitor", 1, c2.cell)
	inq.religion = r1
	inq.charges = 2
	check(Religion.can_remove_heresy(w, inq), "heresy to remove")
	check(Religion.remove_heresy(w, inq.id), "removed")
	check_eq(c2.religion, r1, "back to its own faith")
	check_eq(int(c2.pressure.get(w.player(0).religion, 0)), 0, "foreign pressure wiped")
	check_eq(Religion.shield_pct(w, c2, w.player(0).religion), 50, "a guarding inquisitor halves foreign pressure")


func test_prophet_evangelizes_a_slot() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var c1: City = s[1]
	var rid: String = w.player(0).religion
	var p: Unit = w.create_unit("prophet", 0, c1.cell)
	p.religion = rid
	p.charges = 4
	check(Religion.can_evangelize(w, p), "can evangelize without followers")
	check(Religion.evangelize(w, p.id), "evangelized")
	check_eq(Religion.open_slots(w, rid), 3, "third slot open")
	check(w.unit(p.id) == null, "prophet spent")


func test_save_keeps_slots_and_charges() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var c1: City = s[1]
	var rid: String = w.player(0).religion
	w.religions[rid]["slots"] = 3
	var m: Unit = w.create_unit("missionary", 0, c1.cell)
	m.religion = rid
	m.charges = 2
	var copy: World = World.from_dict(w.data, JSON.parse_string(JSON.stringify(w.to_dict())))
	check_eq(Religion.open_slots(copy, rid), 3, "slots saved")
	var m2: Unit = copy.unit(m.id)
	check(m2 != null and m2.charges == 2 and m2.religion == rid, "charges and religion saved")


func test_ai_uses_religion() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var c2: City = s[2]
	w.player(0).human = false
	w.player(0).techs["mysticism"] = true
	c2.religion = w.player(0).religion
	Religion.ai_turn(w, 0)
	check_eq(Religion.open_slots(w, w.player(0).religion), 3, "AI opens a slot")
	check_eq((w.religions[w.player(0).religion]["beliefs"] as Array).size(), 3, "and fills it")
	var bought := 0
	for u: Unit in w.units_of(0):
		if Religion.is_religious(w, u):
			bought += 1
	check(bought >= 1, "AI buys a missionary")
