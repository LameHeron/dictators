extends TestCase
## Infopedia model over the real game data.

const DATA_PATH: String = "res://assets/build/data.json"

var pedia: Infopedia


func before_each() -> void:
	pedia = Infopedia.new(GameData.from_file(DATA_PATH))


func _has_link(groups: Array, field: String, type_name: String, id: String) -> bool:
	for g: Dictionary in groups:
		if g["field"] == field and (g["links"] as Array).has([type_name, id]):
			return true
	return false


func test_every_object_is_listed_once() -> void:
	var seen: Dictionary = {}
	for c: String in pedia.categories():
		for e: Dictionary in pedia.entries(c):
			if e["type"] == Infopedia.CONCEPTS:
				continue
			var k: String = "%s/%s" % [e["type"], e["id"]]
			check(not seen.has(k), "listed twice: " + k)
			seen[k] = true
	var total := 0
	for t: String in pedia.data.type_names():
		total += pedia.data.all(t).size()
	check_eq(seen.size(), total, "objects listed")


func test_categories_in_order() -> void:
	var cats: PackedStringArray = pedia.categories()
	check_eq(cats[0], Infopedia.CONCEPTS, "concepts first")
	check(cats.has("wonders") and cats.has("projects"), "wonders and projects split from buildings")
	check(cats.find("units") < cats.find("techs"), "units before techs")
	check_eq(pedia.category_of("buildings", "pyramids"), "wonders", "pyramids are a wonder")
	check_eq(pedia.category_of("buildings", "library"), "buildings", "library is a building")


func test_entries_are_grouped_by_era() -> void:
	var last := -1
	var eras: PackedStringArray = pedia.data.ids("eras")
	for e: Dictionary in pedia.entries("techs"):
		var g: Array = e["group"]
		check_eq(str(g[0]), "eras", "techs grouped by era")
		var i: int = eras.find(str(g[1]))
		check(i >= last, "eras in order at " + str(e["id"]))
		last = i


func test_unit_era_comes_from_its_technology() -> void:
	var tech: String = str(pedia.data.find("units", "legion")["requires_tech"])
	check_eq(pedia.era_of("units", "legion"), str(pedia.data.find("techs", tech)["era"]), "legion era")
	check_eq(pedia.era_of("units", "praetorians"), pedia.era_of("units", "legion"), "unique unit takes the era of what it replaces")


func test_references_both_ways() -> void:
	var from: Array = pedia.links_from("units", "praetorians")
	check(_has_link(from, "unique_to", "civilizations", "romans"), "praetorians -> romans")
	check(_has_link(from, "replaces", "units", "legion"), "praetorians -> legion")
	var tech: String = str(pedia.data.find("districts", "industrial")["requires_tech"])
	check(_has_link(pedia.links_to("techs", tech), "requires_tech", "districts", "industrial"), "tech unlocks the industrial zone")
	check(_has_link(pedia.links_to("specialists", "engineer"), "specialists", "districts", "industrial"), "engineer slot in the industrial zone")
	check(_has_link(pedia.links_to("civilizations", "romans"), "unique_to", "units", "praetorians"), "romans' unique unit")
	for g: Dictionary in pedia.links_from("buildings", "pyramids"):
		for l: Array in g["links"]:
			check(pedia.data.has_item(str(l[0]), str(l[1])), "link exists: %s" % [l])


func test_facts_skip_references_and_art() -> void:
	var keys: Array = []
	for f: Array in pedia.facts("units", "legion"):
		keys.append(f[0])
	check(keys.has("attack") and keys.has("cost") and keys.has("era"), "numbers shown")
	check(not keys.has("requires_tech") and not keys.has("glyph") and not keys.has("sprites"), "no references or art in facts")


func test_concepts_and_their_links() -> void:
	check(pedia.concepts().size() >= 10, "concept articles")
	for c: Dictionary in pedia.concepts():
		var cid: String = c["id"]
		check(not pedia.title(Infopedia.CONCEPTS, cid, "ru").is_empty(), "concept title " + cid)
		check_eq(pedia.concept_links(cid).size(), (c.get("see", []) as Array).size(), "every link of %s resolves" % cid)


func test_search_by_localized_name() -> void:
	var found: Array = pedia.search("пирамид", "ru")
	check(found.any(func(e: Dictionary) -> bool: return e["id"] == "pyramids"), "found pyramids in Russian")
	check(pedia.search("Pyramids", "ru").size() >= 1, "English names match too")
	check(pedia.search("   ", "ru").is_empty(), "empty query finds nothing")
