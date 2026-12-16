extends TestCase
## Manufactured resources: quartz -> silicon wafers -> microchips (core/industry.gd).


func _setup() -> Array:
	var w: World = TestHelpers.flat_world(30, 14)
	var a: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var f: City = w.found_city(w.create_unit("settlers", 1, Vector2i(20, 6)).id)
	w.meet(0, 1)
	return [w, a, f]


func test_quartz_shows_with_semiconductors() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	TestHelpers.give_resource(w, a, "quartz")
	check(not Trade.has_resource(w, 0, "quartz"), "quartz means nothing before Semiconductors")
	w.player(0).techs["semiconductors"] = true
	w.turn += 1   # research lands between turns; the cache follows the turn
	check(Trade.has_resource(w, 0, "quartz"), "held with Semiconductors")


func test_no_wafers_no_chips() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	a.buildings.append("factory")
	a.buildings.append("chip_fab")
	check(not Trade.has_resource(w, 0, "microchips"), "a fab without wafers makes nothing")
	var plants: Array[Dictionary] = Industry.city_plants(w, a)
	check_eq(plants.size(), 1, "the fab is listed")
	check_eq(int(plants[0]["amount"]), 0, "idle")
	check_eq(plants[0]["missing"], ["silicon_wafers"], "it waits for wafers")


func test_the_whole_chain_in_one_city() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	w.player(0).techs["semiconductors"] = true
	w.player(0).techs["integrated_circuits"] = true
	TestHelpers.give_resource(w, a, "quartz")
	# The fab is listed first, so the chain must resolve out of order.
	a.buildings.append("factory")
	a.buildings.append("chip_fab")
	check(not Trade.has_resource(w, 0, "silicon_wafers"), "no wafer plant yet")
	a.buildings.append("wafer_plant")
	check(Trade.has_resource(w, 0, "silicon_wafers"), "quartz -> wafers (the cache sees the new building)")
	check(Trade.has_resource(w, 0, "microchips"), "wafers -> chips")
	check_eq(Industry.output_of(w, 0, "microchips"), 1, "1 chip a turn without energy")
	check_eq(int(Trade.own_resources(w, 0)["microchips"]), 1, "own resources count the units")


func test_energy_doubles_the_output() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	TestHelpers.give_made(w, a, "microchips")
	w.player(0).techs["semiconductors"] = true
	check_eq(Industry.output_of(w, 0, "microchips"), 1, "unpowered")
	a.buildings.append("nuclear_plant")
	w.turn += 1   # a new turn refreshes the cache like the game does
	check(w.city_powered(a), "the plant powers the city")
	check_eq(Industry.output_of(w, 0, "microchips"), int(w.data.rule("industry.powered_output", 2)), "powered")


func test_chips_gate_modern_units_and_projects() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var p: Player = w.player(0)
	for t: String in ["combined_arms", "drones", "the_internet", "semiconductors"]:
		p.techs[t] = true
	TestHelpers.give_resource(w, a, "oil")
	TestHelpers.give_resource(w, a, "aluminum")
	TestHelpers.give_resource(w, a, "lithium")
	p.techs["refining"] = true
	p.techs["electricity"] = true
	p.techs["electronics"] = true
	check(not w.can_produce(a, "unit", "modern_armor"), "no chips, no modern armor")
	check(not w.can_produce(a, "unit", "strike_drone"), "no chips, no drones")
	check_eq(Trade.missing(w, 0, w.data.find("buildings", "internet_hub")), ["microchips"] as Array[String], "the Internet needs chips")
	TestHelpers.give_made(w, a, "microchips")
	check(w.can_produce(a, "unit", "modern_armor"), "chips unlock modern armor")
	check(w.can_produce(a, "unit", "strike_drone"), "and drones")
	check(Trade.missing(w, 0, w.data.find("buildings", "internet_hub")).is_empty(), "and the Internet")


func test_imported_wafers_feed_a_fab() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	a.buildings.append("factory")
	a.buildings.append("chip_fab")
	w.treaties.append({"kind": "resource", "a": 1, "b": 0, "id": "silicon_wafers", "until": w.turn + 30})
	check(Trade.has_resource(w, 0, "microchips"), "wafers bought abroad still make chips")


func test_chips_can_be_traded() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	w.player(0).techs["semiconductors"] = true
	TestHelpers.give_made(w, a, "microchips")
	var offer: Array[Dictionary] = Diplomacy.offerable(w, 0, 1)
	var found := false
	for it: Dictionary in offer:
		if str(it["kind"]) == "resource" and str(it["id"]) == "microchips":
			found = true
	check(found, "chips are offered in deals")
	check(Diplomacy.value_get(w, 1, 0, {"kind": "resource", "id": "microchips"}) > Diplomacy.value_get(w, 1, 0, {"kind": "resource", "id": "iron"}),
		"chips are worth more than raw iron")
	check(not Trade.has_resource(w, 1, "microchips"), "the partner has none")
	Diplomacy.execute(w, 0, 1, [{"kind": "resource", "id": "microchips"}], [])
	check(Trade.has_resource(w, 1, "microchips"), "the partner gets chips by the deal")


func test_ai_builds_the_chain_in_order() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var p: Player = w.player(0)
	for t: String in ["semiconductors", "integrated_circuits", "industrialization", "electricity"]:
		p.techs[t] = true
	var site: Array[Vector2i] = w.district_sites(a, "industrial")
	a.districts[site[0]] = "industrial"
	a.buildings.append("factory")
	TestHelpers.give_resource(w, a, "quartz")
	check_eq(Industry.ai_producer(w, a), "wafer_plant", "wafers first: no fab without them")
	a.buildings.append("wafer_plant")
	check_eq(Industry.ai_producer(w, a), "chip_fab", "then the fab")
	a.buildings.append("chip_fab")
	check_eq(Industry.ai_producer(w, a), "", "nothing more once chips flow")


func test_manufactured_resources_are_never_on_the_map() -> void:
	var data: GameData = TestHelpers.data()
	for rid: String in ["silicon_wafers", "microchips"]:
		var rd: Dictionary = data.find("resources", rid)
		check_eq(str(rd.get("kind", "")), "manufactured", rid + " is manufactured")
		check((rd.get("terrain", []) as Array).is_empty(), rid + " has no terrain")
	check_eq(str(data.find("buildings", "chip_fab").get("produces_resource", "")), "microchips", "made by the fab")
