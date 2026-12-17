extends TestCase
## The Earth maps (maps/earth, built by tools/gen_earth from real geodata).

const SIZES: Array[String] = ["medium", "large", "very_large", "huge"]
const DIMS: Array[Vector2i] = [Vector2i(100, 60), Vector2i(140, 84), Vector2i(200, 120), Vector2i(284, 170)]


func _load(size: String) -> HexMap:
	return HexMap.from_file("res://assets/build/maps/earth/%s.json" % size)


func test_earth_maps_are_complete() -> void:
	var data: GameData = TestHelpers.data()
	var civs: Array = []
	for c: Dictionary in data.all("civilizations"):
		if bool(c.get("playable", true)):
			civs.append(str(c["id"]))
	for i: int in SIZES.size():
		var m: HexMap = _load(SIZES[i])
		check(m != null, "%s loads" % SIZES[i])
		if m == null:
			continue
		m.land_lookup = {}
		for t: Dictionary in data.all("terrain"):
			m.land_lookup[t["id"]] = t.get("domain", "land") == "land"
		check_eq(Vector2i(m.width, m.height), DIMS[i], "%s size" % SIZES[i])
		check(m.wrap_x, "the globe wraps east-west")
		check(m.has_climate(), "%s has real climate" % SIZES[i])
		var land := 0
		for k: int in m.size():
			if m.is_land_index(k):
				land += 1
		var ratio: float = float(land) / float(m.size())
		check(ratio > 0.25 and ratio < 0.45, "%s land share %f (Earth ~29%% plus the polar ice)" % [SIZES[i], ratio])
		# Every civilization has its historical start, on land, apart from the others.
		var seen: Dictionary = {}
		for s: Dictionary in m.starts:
			var cell := Vector2i(int(s["x"]), int(s["y"]))
			check(m.is_land_index(m.index_of(cell)), "%s start of %s on land" % [SIZES[i], s["civ"]])
			for other: Vector2i in seen.values():
				check(m.distance(cell, other) >= 3, "%s starts of %s apart" % [SIZES[i], s["civ"]])
			seen[str(s["civ"])] = cell
		for c2: String in civs:
			check(seen.has(c2), "%s has a start for %s" % [SIZES[i], c2])
		# Every natural wonder sits on its own terrain.
		var wonders: Dictionary = {}
		for cell2: Vector2i in m.natural_wonders:
			var nw: Dictionary = data.find("natural_wonders", m.natural_wonders[cell2])
			check((nw["terrain"] as Array).has(m.terrain_at(cell2)), "%s %s on %s" % [SIZES[i], nw["id"], m.terrain_at(cell2)])
			wonders[m.natural_wonders[cell2]] = true
		check_eq(wonders.size(), data.all("natural_wonders").size(), "%s has every natural wonder" % SIZES[i])
		check(m.rivers.size() > 100, "%s has rivers" % SIZES[i])
		check(m.deltas.size() >= 10, "%s has the big deltas" % SIZES[i])
		check(m.volcanoes.size() >= 15, "%s has volcanoes" % SIZES[i])
		for cell3: Vector2i in m.resources:
			var res: Dictionary = data.find("resources", m.resources[cell3])
			check((res["terrain"] as Array).has(m.terrain_at(cell3)), "%s resource on allowed terrain" % SIZES[i])


func test_earth_geography_is_real() -> void:
	var m: HexMap = _load("large")
	if m == null:
		check(false, "large Earth loads")
		return
	var starts: Dictionary = {}
	for s: Dictionary in m.starts:
		starts[str(s["civ"])] = Vector2i(int(s["x"]), int(s["y"]))
	# Rows run from 90N to 90S: Egypt lies north of the Zulus, Russia north of India.
	check(starts["egyptians"].y < starts["zulus"].y, "Egypt north of Zululand")
	check(starts["russians"].y < starts["indians"].y, "Russia north of India")
	# Columns run east from 168W: the Americas, then Europe, then East Asia.
	check(starts["aztecs"].x < starts["english"].x and starts["english"].x < starts["chinese"].x, "west to east")
	# The equator is hot and wet, the north cold: Amazon jungle, Siberian frost.
	var amazon := Vector2i(-1, -1)
	for c: Vector2i in m.natural_wonders:
		if m.natural_wonders[c] == "amazon":
			amazon = c
	check(amazon.x >= 0 and m.temperature[m.index_of(amazon)] > 22.0, "the Amazon is tropical")
	check(m.humidity[m.index_of(amazon)] > 70.0, "the Amazon is wet")
	var siberia: float = m.temperature[m.index_of(Vector2i(starts["russians"].x + 20, starts["russians"].y - 6))]
	check(siberia < 0.0, "northern Siberia freezes (%f)" % siberia)


func test_world_starts_on_earth() -> void:
	var m: HexMap = _load("medium")
	if m == null:
		check(false, "medium Earth loads")
		return
	var world := World.new()
	var civs: Array[String] = ["egyptians", "greeks", "chinese", "aztecs"]
	var humans: Array[bool] = [true, false, false, false]
	world.setup(TestHelpers.data(), m, civs, humans, 7)
	var start_of: Dictionary = {}
	for s: Dictionary in m.starts:
		start_of[str(s["civ"])] = Vector2i(int(s["x"]), int(s["y"]))
	for p: Player in world.players:
		var found := false
		for u: Unit in world.units.values():
			if u.owner == p.id and u.cell == start_of[p.civ]:
				found = true
		check(found, "%s begins at its historical start" % p.civ)
