extends TestCase
## Checks the per-object folder layout against the built data.json.

const OBJECTS: String = "res://assets/objects"


func test_every_folder_is_built() -> void:
	var data: GameData = TestHelpers.data()
	for type_name: String in DirAccess.get_directories_at(OBJECTS):
		check(data.has_type(type_name), "type %s is in data.json" % type_name)
		var folders: PackedStringArray = DirAccess.get_directories_at(OBJECTS.path_join(type_name))
		check_eq(data.all(type_name).size(), folders.size(), "%s: one item per folder" % type_name)
		for id: String in folders:
			check(data.has_item(type_name, id), "%s/%s is in data.json" % [type_name, id])


func test_sprites_exist_for_terrain_units_and_districts() -> void:
	var data: GameData = TestHelpers.data()
	for type_name: String in ["terrain", "units", "districts", "resources"]:
		for item: Dictionary in data.all(type_name):
			var path: String = str((item.get("sprites", {}) as Dictionary).get("sprite", ""))
			check(not path.is_empty() and FileAccess.file_exists(path), "%s/%s has sprite.png" % [type_name, item["id"]])
	var center: Dictionary = data.find("districts", "city_center").get("sprites", {})
	for name: String in ["city_1", "city_2", "city_3", "walls"]:
		check(center.has(name), "city_center has %s.png" % name)


func test_descriptions_in_both_languages() -> void:
	var data: GameData = TestHelpers.data()
	for type_name: String in data.type_names():
		for item: Dictionary in data.all(type_name):
			var d: Dictionary = item.get("description", {})
			check(not str(d.get("en", "")).is_empty() and not str(d.get("ru", "")).is_empty(), "%s/%s has en and ru description" % [type_name, item["id"]])


func test_object_sounds_are_built() -> void:
	var data: GameData = TestHelpers.data()
	var sounds: Dictionary = (JSON.parse_string(FileAccess.get_file_as_string("res://assets/build/sounds.json")) as Dictionary)["sounds"]
	for item: Dictionary in data.all("units"):
		for event: String in (item.get("sounds", {}) as Dictionary):
			check(sounds.has(str(item["sounds"][event])), "sound %s is built" % item["sounds"][event])
	check(data.find("units", "catapult").get("sounds", {}).has("attack"), "catapult has its own attack sound")
