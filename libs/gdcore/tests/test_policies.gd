extends TestCase
## Government policy slots with civic cards (core/policies.gd) and taxation (core/taxes.gd).


func _world() -> World:
	var w: World = TestHelpers.flat_world()
	w.found_city(w.create_unit("settlers", 0, Vector2i(5, 5)).id)
	return w


func test_every_civic_has_a_card_and_governments_have_slots() -> void:
	var data: GameData = TestHelpers.data()
	for c: Dictionary in data.all("civics"):
		check(c.has("card"), "%s has a policy card" % c["id"])
	for g: Dictionary in data.all("governments"):
		if bool(g.get("selectable", true)):
			check(not (g.get("policy_slots", {}) as Dictionary).is_empty(), "%s has slots" % g["id"])


func test_slots_follow_government_and_civics() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	p.government = "despotism"
	check_eq(Policies.slot_keys(w, 0), ["military:0", "economic:0"] as Array[String], "despotism: two slots")
	p.government = "democracy"
	var n: int = Policies.slot_keys(w, 0).size()
	p.civics["political_philosophy"] = true
	check_eq(Policies.slot_keys(w, 0).size(), n + 1, "political philosophy adds a wildcard")
	p.government = "anarchy"
	check(Policies.slot_keys(w, 0).is_empty(), "no slots in anarchy")


func test_cards_fit_their_kind_or_wildcard() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	p.government = "republic"
	p.civics["craftsmanship"] = true      # economic card
	p.civics["military_tradition"] = true  # military card
	p.policy_free = true
	check(not Policies.set_card(w, 0, "military:0", "craftsmanship"), "economic card not in a military slot")
	check(Policies.set_card(w, 0, "economic:0", "craftsmanship"), "economic card in an economic slot")
	check(Policies.set_card(w, 0, "wildcard:0", "military_tradition"), "any card in a wildcard slot")
	check(not Policies.set_card(w, 0, "economic:0", "oral_tradition"), "only unlocked cards")
	var pe: Array[Dictionary] = Modifiers.player_effects(w, p)
	check(Modifiers.total(pe, "production_pct", {"target": "unit"}) >= 25, "the Agoge card works")
	# Moving a card frees its old slot.
	check(Policies.set_card(w, 0, "military:0", "military_tradition"), "card moves")
	check(not p.policies.has("wildcard:0"), "old slot is empty")


func test_changes_cost_gold_unless_free() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	p.government = "monarchy"
	p.civics["craftsmanship"] = true
	p.policy_free = false
	p.gold = 0
	check(Policies.swap_cost(w, 0) > 0, "changes cost gold")
	check(not Policies.set_card(w, 0, "economic:0", "craftsmanship"), "too poor")
	p.gold = 500
	check(Policies.set_card(w, 0, "economic:0", "craftsmanship"), "paid")
	check(p.gold < 500, "gold spent")
	p.policy_free = true
	p.civics["early_empire"] = true
	var g: int = p.gold
	check(Policies.set_card(w, 0, "economic:0", "early_empire"), "free swap")
	check_eq(p.gold, g, "no gold spent")


func test_adopting_a_civic_opens_a_free_window() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	p.civic = "craftsmanship"
	p.civic_progress = 0
	w._advance_civics(p, 10000)
	check(p.civics.has("craftsmanship"), "civic adopted")
	check(p.policy_free, "free changes after a civic")
	w._end_player_turn(0)
	check(not p.policy_free or p.civics.size() > 1, "the window closes at the end of the next turn")


func test_revolution_drops_cards_without_room() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	p.government = "democracy"
	p.civics["oral_tradition"] = true
	p.civics["political_philosophy"] = true
	p.policy_free = true
	check(Policies.set_card(w, 0, "diplomatic:1", "oral_tradition"), "second diplomatic slot")
	w._set_government(p, "despotism")
	check(p.policies.is_empty(), "despotism has no diplomatic slots")
	check(p.policy_free, "free changes after the revolution")


func test_policies_saved() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	p.policies["economic:0"] = "craftsmanship"
	p.tax_level = "high"
	var copy: World = World.from_dict(w.data, JSON.parse_string(JSON.stringify(w.to_dict())))
	check_eq(str(copy.player(0).policies.get("economic:0", "")), "craftsmanship", "card saved")
	check_eq(copy.player(0).tax_level, "high", "tax level saved")


func test_ai_fills_slots() -> void:
	var w: World = _world()
	var p: Player = w.player(1)
	p.government = "monarchy"
	for c: String in ["craftsmanship", "military_tradition", "oral_tradition", "early_empire"]:
		p.civics[c] = true
	p.policy_free = true
	Policies.ai_fill(w, 1)
	# Monarchy: 2 military, 1 economic, 1 diplomatic; one military and one economic card
	# each, so the second economic card has no room and one military slot stays empty.
	check_eq(Policies.active(w, 1).size(), 3, "every slot it can fill is filled")


func test_tax_levels() -> void:
	var w: World = _world()
	var p: Player = w.player(0)
	check_eq(Taxes.level_id(w, 0), "normal", "normal by default")
	check(Taxes.effects(w, p).is_empty(), "normal taxes change nothing")
	check(Taxes.step(w, 0, 1), "raise taxes")
	var pe: Array[Dictionary] = Modifiers.player_effects(w, p)
	check(Modifiers.total(pe, "yield_pct", {"yield": "gold"}) >= 30, "high taxes bring gold")
	check(Modifiers.total(Taxes.effects(w, p), "content") < 0, "and unrest")
	check(Taxes.set_level(w, 0, "minimal"), "lowest level")
	check(not Taxes.step(w, 0, -1), "nothing below minimal")
	check(Modifiers.total(Taxes.effects(w, p), "content") > 0, "minimal taxes please people")
