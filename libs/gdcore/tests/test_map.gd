extends TestCase


func test_tiny_map_loads() -> void:
	var m: HexMap = HexMap.from_file(TestHelpers.TINY_MAP)
	check(m != null, "map loads")
	if m == null:
		return
	check_eq(m.width, 16, "width")
	check_eq(m.height, 10, "height")
	check_eq(m.terrain_at(Vector2i(0, 0)), "ocean", "corner is ocean")
	check_eq(m.resource_at(Vector2i(8, 3)), "gold", "gold")
	check_eq(m.terrain_at(Vector2i(-1, 0)), "", "outside the map")
	check(m.has_river(Vector2i(7, 4)), "river cell")
	check_eq(m.rivers.get(Vector2i(7, 4)), Vector2i(7, 5), "river flows downstream")


func test_wrap_x() -> void:
	var m := HexMap.filled(10, 4, "grassland")
	m.wrap_x = true
	m.set_terrain(Vector2i(0, 1), "hills")
	check_eq(m.terrain_at(Vector2i(10, 1)), "hills", "x wraps")
	check_eq(m.neighbors(Vector2i(0, 1)).size(), 6, "6 neighbors at the edge with wrap_x")
	check_eq(m.distance(Vector2i(0, 1), Vector2i(9, 1)), 1, "distance across the seam")


func test_map_dict_roundtrip() -> void:
	var m: HexMap = HexMap.from_file(TestHelpers.TINY_MAP)
	m.set_improvement(Vector2i(4, 4), "road", "road")
	var copy := HexMap.new()
	check_eq(copy.load_dict(m.to_dict()), OK, "reload")
	check_eq(copy.terrain, m.terrain, "terrain")
	check_eq(copy.resources, m.resources, "resources")
	check_eq(copy.rivers, m.rivers, "rivers")
	check_eq(copy.improvement_at(Vector2i(4, 4), "road"), "road", "improvement")


func test_generator_is_deterministic_and_sane() -> void:
	var data: GameData = TestHelpers.data()
	var preset: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/build/generators/continents.json"))
	var a: HexMap = MapGenerator.generate(data, preset, 7, 60, 40)
	var b: HexMap = MapGenerator.generate(data, preset, 7, 60, 40)
	var c: HexMap = MapGenerator.generate(data, preset, 8, 60, 40)
	check_eq(a.terrain, b.terrain, "same seed, same map")
	check(a.terrain != c.terrain, "different seed, different map")
	var land := 0
	for i: int in a.size():
		if a.is_land_index(i):
			land += 1
	var ratio: float = float(land) / float(a.size())
	check(ratio > 0.2 and ratio < 0.55, "land ratio is reasonable (%f)" % ratio)
	check(a.rivers.size() > 0, "has rivers")
	check(a.resources.size() > 0, "has resources")
	for cell: Vector2i in a.resources:
		var res: Dictionary = data.find("resources", a.resources[cell])
		check((res["terrain"] as Array).has(a.terrain_at(cell)), "resource on allowed terrain")


func test_yaml_keeps_deposits() -> void:
	var m := HexMap.filled(8, 6, "hills")
	m.set_resource(Vector2i(2, 2), "iron")
	m.deposits[Vector2i(2, 2)] = {"depth": 1, "amount": 120}
	var yaml: String = MapIO.to_yaml(m)
	check(yaml.contains("{ x: 2, y: 2, id: iron, depth: 1, amount: 120 }"), "deposit written to YAML")
	var copy := HexMap.new()
	copy.load_dict(m.to_dict())
	check_eq(copy.deposits.get(Vector2i(2, 2)), {"depth": 1, "amount": 120}, "deposit kept in dict form")
