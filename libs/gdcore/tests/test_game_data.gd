extends TestCase

const DATA_PATH: String = "res://assets/build/data.json"


func _sample() -> Dictionary:
	return {
		"format": 2,
		"types": {
			"units": [
				{"id": "warriors", "name": {"en": "Warriors", "ru": "Воины"}, "attack": 1.0},
				{"id": "phalanx", "name": {"en": "Phalanx", "ru": "Фаланга"}, "attack": 1.0},
			],
		},
		"config": {"rules": {"city": {"min_distance": 3.0}}, "strings": {"hello": {"en": "Hello %s", "ru": "Привет %s"}}},
	}


func test_load_dict_indexes_by_id() -> void:
	var gd := GameData.new()
	check_eq(gd.load_dict(_sample()), OK, "load_dict")
	check(gd.has_item("units", "phalanx"), "has phalanx")
	check(not gd.has_item("units", "tank"), "no tank")
	check_eq(gd.ids("units"), PackedStringArray(["warriors", "phalanx"]), "id order")
	check_eq(GameData.int_of(gd.get_item("units", "warriors"), "attack"), 1, "attack as int")
	check_eq(gd.rule_int("city.min_distance"), 3, "rule by path")
	check_eq(gd.rule("city.missing", 7), 7, "rule default")
	check_eq(gd.ui("hello", "ru") % "мир", "Привет мир", "ui string")


func test_localized_text() -> void:
	var gd := GameData.new()
	gd.load_dict(_sample())
	var item: Dictionary = gd.get_item("units", "warriors")
	check_eq(GameData.text_of(item, "name", "ru"), "Воины", "ru")
	check_eq(GameData.text_of(item, "name", "de"), "Warriors", "falls back to en")


func test_rejects_duplicates_and_wrong_format() -> void:
	var gd := GameData.new()
	var bad: Dictionary = _sample()
	(bad["types"]["units"] as Array).append({"id": "warriors"})
	check_eq(gd.load_dict(bad), ERR_INVALID_DATA, "duplicate id")
	check_eq(gd.load_dict({"format": 99, "types": {}}), ERR_INVALID_DATA, "foreign format")


func test_built_data_is_consistent() -> void:
	var gd := GameData.new()
	check_eq(gd.load_file(DATA_PATH), OK, "data.json loads (tools/build_data)")
	for t: String in ["terrain", "resources", "units", "civilizations", "techs", "districts", "buildings", "governments", "civics", "beliefs", "specialists"]:
		check(gd.all(t).size() > 0, "has items of type " + t)
	check(gd.rule_int("city.min_distance") > 0, "rules are present")
	check(not gd.config("strings").is_empty(), "strings are present")
