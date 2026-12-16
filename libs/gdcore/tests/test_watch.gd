extends TestCase
## Signal fires and watchtowers: vision, the alarm chain, burning posts.


func _setup() -> Array:
	var w: World = TestHelpers.flat_world(30, 14)
	var a: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	return [w, a]


func test_post_shares_the_tile_with_fields() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var cell := Vector2i(6, 6)
	var u: Unit = w.create_unit("workers", 0, cell, (s[1] as City).id)
	w.map.set_improvement(cell, "land", "farm")
	w.map.set_improvement(cell, "road", "road")
	check(w.can_build_improvement(u, "signal_fire"), "a signal fire on a farm with a road")
	check(not w.can_build_improvement(u, "watchtower"), "a watchtower needs masonry")
	w.player(0).techs["masonry"] = true
	check(w.can_build_improvement(u, "watchtower"), "a watchtower with masonry")
	w.start_build(u.id, "signal_fire")
	for i: int in 3:
		w._begin_player_turn(0)
	check_eq(w.map.improvement_at(cell, "watch"), "signal_fire", "built")
	check_eq(w.map.improvement_at(cell, "land"), "farm", "the farm stays")
	check_eq(w.map.improvement_at(cell, "road"), "road", "the road stays")


func test_post_sees_without_units() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var post := Vector2i(14, 6)
	w.update_visibility(0)
	check(not w.is_visible(0, Vector2i(16, 6)), "nothing seen there yet")
	w.map.set_improvement(post, "watch", "signal_fire")
	w.watch = {"owner": {post: 0}}
	w.update_visibility(0)
	check(w.is_visible(0, Vector2i(16, 6)), "2 tiles from the fire")
	check(not w.is_visible(0, Vector2i(17, 6)), "not 3 tiles on flat land")
	w.map.set_terrain(post, "hills")
	w.update_visibility(0)
	check(w.is_visible(0, Vector2i(17, 6)), "3 tiles from a hill")


func test_alarm_runs_along_the_chain_and_warns_the_city() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var near := Vector2i(9, 6)    # 4 tiles from the city
	var far := Vector2i(13, 6)    # 4 tiles further, out of the city's range
	for c: Vector2i in [near, far]:
		w.map.set_improvement(c, "watch", "signal_fire")
	w.watch = {"owner": {near: 0, far: 0}}
	var guard: Unit = w.create_unit("warriors", 0, a.cell, a.id)
	var calm: float = Combat.defense_strength(w, guard)
	w.create_unit("warriors", 1, Vector2i(15, 6))
	w._begin_player_turn(0)
	check(not WatchPosts.is_lit(w, far), "no fire in peace")
	w.declare_war(1, 0)
	w._begin_player_turn(0)
	check(WatchPosts.is_lit(w, far), "the far fire sees the enemy")
	check(WatchPosts.is_lit(w, near), "the near fire got the signal")
	check(WatchPosts.is_alerted(w, a), "the city is warned")
	check(Combat.defense_strength(w, guard) > calm, "warned defenders stand stronger")
	var told := false
	for m: Dictionary in w.messages:
		if m["key"] == "msg_signal_fires" and int(m["player"]) == 0:
			told = true
	check(told, "the player is told")
	var w2: World = World.from_dict(w.data, JSON.parse_string(JSON.stringify(w.to_dict())))
	check(WatchPosts.is_lit(w2, near), "fires survive a save")
	check_eq(WatchPosts.post_owner(w2, far), 0, "owner survives a save")


func test_watchtower_defense_and_burning() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var post := Vector2i(12, 6)
	var guard: Unit = w.create_unit("warriors", 0, Vector2i(11, 6))
	var before: float = Combat.defense_strength(w, guard)
	w.map.set_improvement(Vector2i(11, 6), "watch", "watchtower")
	w.watch = {"owner": {Vector2i(11, 6): 0}}
	check(Combat.defense_strength(w, guard) > before, "the tower helps its defenders")
	w.map.set_improvement(post, "watch", "watchtower")
	w.watch["owner"][post] = 0
	var raider: Unit = w.create_unit("warriors", 1, Vector2i(13, 6))
	w.move_unit(raider.id, post)
	check_eq(w.map.improvement_at(post, "watch"), "watchtower", "peace: the tower stands")
	raider.moves_left = w.full_moves(raider)
	w.move_unit(raider.id, Vector2i(13, 6))
	w.declare_war(1, 0)
	raider.moves_left = w.full_moves(raider)
	w.move_unit(raider.id, post)
	check_eq(w.map.improvement_at(post, "watch"), "", "war: the tower is burned")
