extends TestCase
## State support: influence, happiness, consequences and defection.


func _two_cities(distance: int) -> Array:
	var w: World = TestHelpers.flat_world(30, 14)
	var a: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var b: City = w.found_city(w.create_unit("settlers", 1, Vector2i(5 + distance, 6)).id)
	return [w, a, b]


func _target(w: World, c: City) -> Dictionary:
	var reports: Dictionary = {}
	for cid: int in w.cities:
		reports[cid] = Economy.compute(w, w.cities[cid])
	return Support.target(w, c, reports)


func test_foreign_culture_lowers_support() -> void:
	var set: Array = _two_cities(4)
	var w: World = set[0]
	var a: City = set[1]
	var b: City = set[2]
	var before: int = int(_target(w, a)["target"])
	for i: int in 3:
		b.buildings.append(["monument", "temple", "amphitheater"][i])
	var after: int = int(_target(w, a)["target"])
	check(after < before, "foreign culture next door lowers the target (%d -> %d)" % [before, after])
	check_eq(int(_target(w, a)["strongest_foreign"]), 1, "the neighbor is the strongest foreign influence")


func test_state_religion_raises_support() -> void:
	var set: Array = _two_cities(12)
	var w: World = set[0]
	var a: City = set[1]
	w.religions["rel_romans"] = {"founder": 0, "beliefs": [], "holy_city": a.id}
	w.player(0).religion = "rel_romans"
	var plain: int = int(_target(w, a)["target"])
	a.religion = "rel_romans"
	check(int(_target(w, a)["target"]) > plain, "following the state religion helps")
	w.religions["rel_greeks"] = {"founder": 1, "beliefs": [], "holy_city": set[2].id}
	a.religion = "rel_greeks"
	check(int(_target(w, a)["target"]) < plain, "a foreign religion hurts")


func test_disorder_weakens_influence() -> void:
	var w: World = TestHelpers.flat_world(30, 14)
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	check_eq(Support.emission_factor(w, {"disorder": true}, c), 0.25, "disorder radiates a quarter")
	c.size = 4
	check(Support.emission_factor(w, {"unhappy": 2}, c) < Support.emission_factor(w, {"unhappy": 0}, c), "unhappy citizens radiate less")


func test_low_support_costs_yields() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	c.size = 6
	w.player(0).techs["bronze_working"] = true
	for cell: Vector2i in w.map.cells_in_radius(c.cell, 1):
		w.map.set_terrain(cell, "forest")
	Economy.auto_assign(w, c)
	c.support = 70
	var base: int = int(Economy.compute(w, c)["totals"]["shields"])
	c.support = 20
	check(int(Economy.compute(w, c)["totals"]["shields"]) < base, "unrest cuts production (%d)" % base)
	check_eq(Support.yield_pct(w, c), -25, "unrest is -25%")
	c.support = 45
	check_eq(Support.yield_pct(w, c), -10, "wavering is -10%")


func test_revolting_city_defects() -> void:
	var set: Array = _two_cities(4)
	var w: World = set[0]
	var b: City = set[2]
	var a: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 11)).id)  # a non-capital city of player 0
	var neighbor: City = set[2]
	for bid: String in ["monument", "temple", "amphitheater"]:
		neighbor.buildings.append(bid)
	a.support = 0
	for i: int in 8:
		w._end_round()
		a.support = 0
		if a.owner != 0:
			break
	check_eq(a.owner, 1, "the city joined the neighbor")
	check(w.capital_of(0) != null and w.capital_of(0).owner == 0, "the capital stays")
	check(b.owner == 1, "the neighbor keeps its city")


func test_support_saved() -> void:
	var w: World = TestHelpers.flat_world()
	var c: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	c.support = 37
	c.unrest_turns = 2
	var copy: World = World.from_dict(w.data, JSON.parse_string(JSON.stringify(w.to_dict())))
	check_eq(copy.city_at(Vector2i(5, 5)).support, 37, "support saved")
	check_eq(copy.city_at(Vector2i(5, 5)).unrest_turns, 2, "unrest saved")
