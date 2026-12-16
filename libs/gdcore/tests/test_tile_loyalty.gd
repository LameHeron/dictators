extends TestCase
## Tile loyalty: population, border tiles going over in war only, garrisons.


## Two cities 4 apart; a worked farm tile of A touches B's land.
func _border() -> Array:
	var w: World = TestHelpers.flat_world(30, 14)
	var a: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var b: City = w.found_city(w.create_unit("settlers", 1, Vector2i(9, 6)).id)
	var cell := Vector2i(7, 6)
	var i: int = w.map.index_of(cell)
	w.tile_owner[i] = 0
	w.tile_city[i] = a.id
	w.tile_owner[w.map.index_of(Vector2i(8, 6))] = 1
	if not a.worked.has(cell):
		a.worked.append(cell)
	w.map.set_improvement(cell, "land", "farm")
	w.tile_loyalty[cell] = 5
	w.tile_pull[cell] = 1
	w.player(0).met[1] = true
	w.player(1).met[0] = true
	return [w, a, b, cell]


func test_population_of_tiles() -> void:
	var set: Array = _border()
	var w: World = set[0]
	var cell: Vector2i = set[3]
	check_eq(TileLoyalty.population(w, cell), 2, "worked farm holds 2 people")
	w.map.set_improvement(cell, "land", "")
	check_eq(TileLoyalty.population(w, cell), 1, "a bare worked tile holds 1")
	check(not TileLoyalty.is_populated(w, cell), "too few to go over or revolt")
	check_eq(TileLoyalty.population(w, (set[1] as City).cell), 0, "the city center follows the city")


func test_tiles_go_over_only_in_war() -> void:
	var set: Array = _border()
	var w: World = set[0]
	var cell: Vector2i = set[3]
	check_eq(TileLoyalty.flip_chance(w, cell), 0.0, "no change of hands in peace")
	w.declare_war(0, 1)
	check(TileLoyalty.flip_chance(w, cell) > 0.0, "a disloyal border tile may go over in war")
	w.tile_loyalty[cell] = 40
	check_eq(TileLoyalty.flip_chance(w, cell), 0.0, "a loyal tile stays")


func test_garrison_lowers_the_chance() -> void:
	var set: Array = _border()
	var w: World = set[0]
	var cell: Vector2i = set[3]
	w.declare_war(0, 1)
	var open: float = TileLoyalty.flip_chance(w, cell)
	w.create_unit("warriors", 0, cell)
	check(TileLoyalty.flip_chance(w, cell) < open, "a unit on the tile steadies it")


func test_flip_moves_the_tile() -> void:
	var set: Array = _border()
	var w: World = set[0]
	var a: City = set[1]
	var b: City = set[2]
	var cell: Vector2i = set[3]
	w.declare_war(0, 1)
	w._flip_tile(cell, 1)
	check_eq(w.owner_at(cell), 1, "the tile changed hands")
	check_eq(w.tile_city_id(cell), b.id, "it joins the nearest enemy city")
	check(not a.worked.has(cell), "the old city no longer works it")


func test_tile_loyalty_is_saved() -> void:
	var set: Array = _border()
	var w: World = set[0]
	var cell: Vector2i = set[3]
	var copy: World = World.from_dict(w.data, w.to_dict())
	check_eq(int(copy.tile_loyalty.get(cell, -1)), 5, "loyalty saved")
	check_eq(int(copy.tile_pull.get(cell, -1)), 1, "pull saved")


func _revolting() -> Array:
	var set: Array = _border()
	var w: World = set[0]
	var a: City = set[1]
	a.support = 10
	w.tile_loyalty[set[3]] = 0
	return set


func test_revolts_need_low_loyalty_and_support() -> void:
	var set: Array = _revolting()
	var w: World = set[0]
	var a: City = set[1]
	var cell: Vector2i = set[3]
	check_eq(Revolts.revolt_chance(w, cell), 3.0, "3% a round in peace")
	w.declare_war(0, 1)
	check_eq(Revolts.revolt_chance(w, cell), 6.0, "6% a round in war")
	a.support = 50
	check_eq(Revolts.revolt_chance(w, cell), 0.0, "a supportive city keeps calm")


func test_militia_only_in_war() -> void:
	var set: Array = _revolting()
	var w: World = set[0]
	var cell: Vector2i = set[3]
	var bandits: int = Revolts.bandit_player(w)
	for i: int in 20:
		check_eq(Revolts.rebel_side(w, cell), bandits, "only bandits in peace")
	w.declare_war(0, 1)
	var militia := 0
	for i2: int in 40:
		if Revolts.rebel_side(w, cell) == 1:
			militia += 1
	check(militia > 0 and militia < 40, "in war the enemy's militia rises some of the time (%d/40)" % militia)


func test_bandits_rise_pillage_and_scatter() -> void:
	var set: Array = _revolting()
	var w: World = set[0]
	var cell: Vector2i = set[3]
	w.data.config("rules")["revolts"]["peace_pct"] = 100
	check_eq(Revolts.update_all(w), 1, "the tile revolts")
	var bid: int = Revolts.bandit_player(w)
	check(not w.units_of(bid).is_empty(), "bandits appear")
	check(w.player(0).is_at_war(bid), "everyone is at war with bandits")
	check(not w.player(bid).alive, "bandits never take a turn")
	check(w.alive_players().size() == 2, "and do not count as a civilization")
	w.data.config("rules")["revolts"]["peace_pct"] = 3
	w.turn += 20
	Revolts.move_bandits(w)
	check(w.units_of(bid).is_empty(), "old bands scatter")
	var copy: World = World.from_dict(w.data, w.to_dict())
	check(copy.player(bid).barbarian, "bandits saved")
