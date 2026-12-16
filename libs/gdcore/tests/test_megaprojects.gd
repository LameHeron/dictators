extends TestCase
## Megaprojects in great cities and demolishing buildings (core/megaprojects.gd).


func _setup() -> Array:
	var w: World = TestHelpers.flat_world(30, 14)
	var cap: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var town: City = w.found_city(w.create_unit("settlers", 0, Vector2i(12, 6)).id)
	var p: Player = w.player(0)
	for t: String in ["history", "scientific_theory", "economics", "steel", "electricity", "mass_production"]:
		p.techs[t] = true
	return [w, cap, town]


func _give_district(w: World, c: City, did: String) -> void:
	for cell: Vector2i in w.map.cells_in_radius(c.cell, 1):
		if cell != c.cell and not c.districts.has(cell):
			c.districts[cell] = did
			return


func test_capital_hosts_megaprojects_ordinary_town_does_not() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var cap: City = s[1]
	var town: City = s[2]
	check(Megaprojects.city_kinds(w, cap).has("capital"), "the first city is the capital")
	check(w.can_produce(cap, "building", "triumphal_arch"), "the capital may build the arch")
	check(w.can_produce(cap, "building", "palace_of_the_people"), "and the palace of the people")
	check(not w.can_produce(town, "building", "triumphal_arch"), "an ordinary town may not")
	check_eq(Megaprojects.site_problem(w, town, w.data.find("buildings", "triumphal_arch")), "mega_no_site", "the reason")


func test_science_and_culture_cities() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var town: City = s[2]
	_give_district(w, town, "campus")
	town.buildings.append("library")
	check(not w.can_produce(town, "building", "academy_of_sciences"), "one campus building is not enough")
	town.buildings.append("university")
	check(Megaprojects.city_kinds(w, town).has("science"), "a science city")
	check(w.can_produce(town, "building", "academy_of_sciences"), "the academy fits a science city")
	check(not w.can_produce(town, "building", "grand_opera"), "the opera wants a culture city")
	check(not w.can_produce(town, "building", "palace_of_the_people"), "the palace of the people wants the capital")
	_give_district(w, town, "theater")
	town.buildings.append("amphitheater")
	town.buildings.append("museum")
	check(Megaprojects.city_kinds(w, town).has("culture"), "now also a culture city")
	check(w.can_produce(town, "building", "grand_opera"), "the opera fits")


func test_once_per_civilization_and_per_city_limit() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var cap: City = s[1]
	var town: City = s[2]
	_give_district(w, town, "theater")
	town.buildings.append_array(["amphitheater", "museum"])
	w.set_production(cap.id, "building", "triumphal_arch")
	check(w.can_produce(cap, "building", "triumphal_arch"), "still valid in the city building it")
	check(not w.can_produce(town, "building", "triumphal_arch"), "not twice at once")
	cap.buildings.append("triumphal_arch")
	cap.production = {}
	check(not w.can_produce(town, "building", "triumphal_arch"), "once per civilization")
	cap.buildings.append("grand_opera")
	check(not w.can_produce(cap, "building", "motherland_monument"), "two megaprojects fill a city")
	check(w.can_produce(town, "building", "motherland_monument"), "another city still can")


func test_megaproject_gives_culture_content_support_and_costs_upkeep() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var cap: City = s[1]
	var before: Dictionary = Economy.compute(w, cap, Modifiers.city_effects(w, cap))
	cap.buildings.append("palace_of_the_people")
	var after: Dictionary = Economy.compute(w, cap, Modifiers.city_effects(w, cap))
	check(int(after["totals"]["culture"]) > int(before["totals"]["culture"]), "more culture")
	check_eq(int(after["totals"]["gold"]), int(before["totals"]["gold"]), "no profit")
	check_eq(int(after["totals"]["shields"]), int(before["totals"]["shields"]), "no production")
	var bd: Dictionary = w.data.find("buildings", "palace_of_the_people")
	check(GameData.int_of(bd, "upkeep") >= 10, "heavy upkeep")
	var content := 0
	var support := 0
	for e: Dictionary in Modifiers.city_effects(w, cap):
		if str(e.get("kind", "")) == "content":
			content += int(e.get("value", 0))
		if str(e.get("kind", "")) == "support":
			support += int(e.get("value", 0))
	check(content >= 3, "content citizens")
	check(support >= 10, "state support")
	var town: City = s[2]
	var town_support := 0
	for e2: Dictionary in Modifiers.city_effects(w, town):
		if str(e2.get("kind", "")) == "support":
			town_support += int(e2.get("value", 0))
	check(town_support >= 3, "the capital's palace steadies every city")


func test_demolish_saves_upkeep_and_refunds() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var cap: City = s[1]
	cap.buildings.append("palace_of_the_people")
	cap.support = 60
	var gold: int = w.player(0).gold
	check(w.cmd.demolish(cap.id, "palace_of_the_people"), "demolished")
	check(not cap.has_building("palace_of_the_people"), "gone")
	check_eq(w.player(0).gold - gold, 600 * 20 / 100, "a fifth of the cost back")
	check_eq(cap.support, 50, "the city resents it")
	check(w.can_produce(cap, "building", "palace_of_the_people"), "may be built again")


func test_demolish_rules() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var cap: City = s[1]
	check(not w.demolish_building(cap.id, w.palace_id()), "the palace stays")
	cap.buildings.append("pyramids")
	check(not w.demolish_building(cap.id, "pyramids"), "wonders stay")
	cap.buildings.append_array(["marketplace", "bank"])
	check_eq(Megaprojects.demolish_problem(w, cap, "marketplace"), "demolish_needed", "the bank needs the marketplace")
	check(w.demolish_building(cap.id, "bank"), "the bank goes")
	check(w.demolish_building(cap.id, "marketplace"), "then the marketplace")
	check(not w.demolish_building(cap.id, "granary"), "nothing to demolish")


func test_demolish_drops_specialists_of_the_building() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var cap: City = s[1]
	cap.size = 4
	cap.buildings.append("library")
	_give_district(w, cap, "campus")
	cap.auto_assign = false
	var slots: int = int(Economy.specialist_slots(w, cap).get("scientist", 0))
	cap.specialists["scientist"] = slots
	w.demolish_building(cap.id, "library")
	check(int(cap.specialists.get("scientist", 0)) <= int(Economy.specialist_slots(w, cap).get("scientist", 0)), "specialists fit the slots left")


func test_demolish_replays_over_the_network() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var cap: City = s[1]
	cap.buildings.append("triumphal_arch")
	var cmd: Dictionary = Commands.make("demolish", [cap.id, "triumphal_arch"])
	check_eq(Commands.check(w, cmd, 0), "", "a valid command for the owner")
	check(Commands.check(w, cmd, 1) != "", "not for another player")
	Commands.apply(w, cmd)
	check(not cap.has_building("triumphal_arch"), "applied")


func test_ai_builds_megaprojects_only_when_rich() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var cap: City = s[1]
	w.player(0).gold = 10
	check_eq(Megaprojects.ai_pick(w, cap), "", "not with an empty treasury")
	w.player(0).gold = 1000
	check_eq(Megaprojects.ai_pick(w, cap), "triumphal_arch", "the cheapest fitting one")
