extends TestCase
## State policy axes (core/state_policy.gd): propaganda, religion, repression,
## monopolies, militarization; their effects, government bounds and the birth rate.


func _world() -> World:
	var w: World = TestHelpers.flat_world()
	w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	w.player(0).government = "despotism"
	return w


func test_axes_have_levels_and_names() -> void:
	var w: World = _world()
	var ids: Array[String] = StatePolicy.axis_ids(w)
	check_eq(ids, ["propaganda", "religion", "repression", "monopolies", "militarization", "education"] as Array[String], "six axes")
	for id: String in ids:
		check_eq(StatePolicy.top_level(w, id), 4, "%s runs 0..4" % id)
	check_eq(StatePolicy.freedom(w, 0), 75, "defaults: a mostly free society")


func test_one_step_per_turn_and_locks() -> void:
	var w: World = _world()
	check(StatePolicy.step(w, 0, "propaganda", 1), "raise propaganda")
	check_eq(StatePolicy.level(w, 0, "propaganda"), 2, "level 2")
	check_eq(StatePolicy.step_block(w, 0, "propaganda", 1), "sp_block_turn", "one step per turn")
	w.turn += 1
	check_eq(StatePolicy.step_block(w, 0, "propaganda", 1), "sp_block_locked", "censorship needs printing")
	w.player(0).techs["printing_press"] = true
	check(StatePolicy.step(w, 0, "propaganda", 1), "censorship once printing is known")
	check(not StatePolicy.step(w, 0, "nonsense", 1), "unknown axis refused")


func test_government_bounds() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	check_eq(StatePolicy.step_block(w, 0, "repression", -1), "sp_block_government", "despotism keeps some repression")
	p.government = "democracy"
	check(StatePolicy.step(w, 0, "repression", -1), "democracy may free the opposition")
	w.turn += 1
	check(StatePolicy.step(w, 0, "repression", 1), "back to 1")
	w.turn += 1
	check_eq(StatePolicy.step_block(w, 0, "repression", 1), "sp_block_government", "no secret police in a democracy")
	w._set_government(p, "fascism")
	check(StatePolicy.level(w, 0, "militarization") >= 2, "fascism militarizes society at once")
	check(StatePolicy.level(w, 0, "propaganda") >= 2, "and turns on propaganda")


func test_effects_reach_modifiers() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	var before: int = Modifiers.total(Modifiers.player_effects(w, p), "support")
	p.state_policy["repression"] = 3
	var pe: Array[Dictionary] = Modifiers.player_effects(w, p)
	check(Modifiers.total(pe, "support") > before, "repression props up support")
	check(Modifiers.total(pe, "yield_pct", {"yield": "science"}) < 0, "and costs science")
	check(StatePolicy.total(w, 0, "revolt_pct") < 0, "and fewer revolts")
	var s: Dictionary = StatePolicy.summary(w, 0)
	check(int(s["stability"]) > 0 and int(s["creativity"]) < 0, "summary: stable but sterile")
	p.state_policy = {"propaganda": 0, "religion": 0, "repression": 0, "monopolies": 0, "militarization": 0}
	s = StatePolicy.summary(w, 0)
	check_eq(StatePolicy.freedom(w, 0), 100, "all free")
	check(int(s["science"]) > 0 and int(s["creativity"]) > 0, "liberty helps science and creativity")
	check(int(s["war_reaction"]) < 0, "but people dislike wars")


func test_birth_rate() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	var c: City = w.cities_of(0)[0]
	var normal: int = int(Economy.compute(w, c)["birth"]["pct"])
	p.state_policy = {"propaganda": 0, "religion": 0, "repression": 0, "monopolies": 0, "militarization": 0}
	var free: int = int(Economy.compute(w, c)["birth"]["pct"])
	check(free < normal, "free societies have fewer children (%d < %d)" % [free, normal])
	c.buildings.append("library")
	c.buildings.append("hospital")
	var rep: Dictionary = Economy.compute(w, c)
	check(int(rep["birth"]["pct"]) < free, "education and medicine lower births")
	check(int(rep["birth"]["education"]) < 0 and int(rep["birth"]["medicine"]) < 0, "parts reported")
	var box_low: int = int(rep["growth_box"])
	p.state_policy = {"religion": 2, "militarization": 2}
	rep = Economy.compute(w, c)
	check(int(rep["birth"]["policy"]) > 0, "faith and the army raise births")
	check(int(rep["growth_box"]) < box_low, "a city grows faster with more births")


func test_war_support() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	var c: City = w.cities_of(0)[0]
	p.state_policy["propaganda"] = 4
	var peace: float = float(Support.preview(w, c)["effects"])
	p.at_war[1] = w.turn
	w.player(1).at_war[0] = w.turn
	check(w.in_war(0), "at war")
	check(float(Support.preview(w, c)["effects"]) > peace, "propaganda rallies people in war")


func test_saved_and_ai() -> void:
	var w: World = _world()
	w.player(0).state_policy["monopolies"] = 3
	w.player(0).state_policy_turn["monopolies"] = 7
	var copy: World = World.from_dict(w.data, JSON.parse_string(JSON.stringify(w.to_dict())))
	check_eq(StatePolicy.level(copy, 0, "monopolies"), 3, "level saved")
	check_eq(int(copy.player(0).state_policy_turn.get("monopolies", -1)), 7, "turn saved")
	var ai: Player = w.player(1)
	ai.government = "fascism"
	ai.state_policy.clear()
	StatePolicy.ai_update(w, 1)
	check(StatePolicy.level(w, 1, "militarization") >= 2, "AI keeps inside its government's bounds")


func test_command() -> void:
	var w: World = _world()
	check(w.cmd.state_policy_step(0, "religion", 1), "command raises religion")
	check_eq(StatePolicy.level(w, 0, "religion"), 2, "applied")


func test_state_education() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	var fr: int = StatePolicy.freedom(w, 0)
	check_eq(StatePolicy.step_block(w, 0, "education", 1), "sp_block_locked", "public schools need writing for all")
	p.techs["literacy"] = true
	check(StatePolicy.step(w, 0, "education", 1), "public primary schools")
	check_eq(StatePolicy.freedom(w, 0), fr, "schools do not count against freedom")
	p.state_policy["education"] = 3
	var s: Dictionary = StatePolicy.summary(w, 0)
	check(int(s["science"]) >= 20, "universal education lifts science")
	check(int(s["birth"]) < 0, "and lowers births")
	check(int(s["gold"]) < 0, "and costs gold")
