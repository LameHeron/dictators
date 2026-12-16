extends TestCase


func test_offset_axial_roundtrip() -> void:
	for y: int in range(-3, 6):
		for x: int in range(-3, 6):
			var c := Vector2i(x, y)
			check_eq(Hex.axial_to_offset(Hex.offset_to_axial(c)), c, "roundtrip %s" % c)


func test_neighbors_are_at_distance_one() -> void:
	for c: Vector2i in [Vector2i(4, 4), Vector2i(4, 5), Vector2i(0, 0)]:
		var ns: Array[Vector2i] = Hex.neighbors(c)
		check_eq(ns.size(), 6, "6 neighbors")
		for n: Vector2i in ns:
			check_eq(Hex.distance(c, n), 1, "neighbor %s of %s" % [n, c])


func test_odd_row_shift() -> void:
	# In odd-r the odd rows are shifted right: (2,1) touches (2,0) and (3,0) above.
	var ns: Array[Vector2i] = Hex.neighbors(Vector2i(2, 1))
	check(ns.has(Vector2i(2, 0)) and ns.has(Vector2i(3, 0)), "upper neighbors of an odd row")
	ns = Hex.neighbors(Vector2i(2, 2))
	check(ns.has(Vector2i(1, 1)) and ns.has(Vector2i(2, 1)), "upper neighbors of an even row")


func test_directions_and_edges() -> void:
	var c := Vector2i(3, 3)
	for d: int in 6:
		check_eq(Hex.direction_to(c, Hex.neighbor(c, d)), d, "direction %d" % d)
		var center: Vector2 = Hex.to_pixel(c, 10.0)
		var mid: Vector2 = (Hex.edge(center, 10.0, d)[0] + Hex.edge(center, 10.0, d)[1]) / 2.0
		var toward: Vector2 = Hex.to_pixel(Hex.neighbor(c, d), 10.0)
		check(mid.distance_to(toward) < mid.distance_to(center) + 0.01, "edge %d faces its neighbor" % d)


func test_spiral_size() -> void:
	check_eq(Hex.spiral(Vector2i(5, 5), 0).size(), 1, "radius 0")
	check_eq(Hex.spiral(Vector2i(5, 5), 1).size(), 7, "radius 1")
	check_eq(Hex.spiral(Vector2i(5, 5), 2).size(), 19, "radius 2")
	for c: Vector2i in Hex.spiral(Vector2i(5, 6), 3):
		check(Hex.distance(Vector2i(5, 6), c) <= 3, "within radius")


func test_pixel_roundtrip() -> void:
	for c: Vector2i in [Vector2i(0, 0), Vector2i(5, 3), Vector2i(7, 8)]:
		check_eq(Hex.from_pixel(Hex.to_pixel(c, 24.0), 24.0), c, "pixel roundtrip %s" % c)
