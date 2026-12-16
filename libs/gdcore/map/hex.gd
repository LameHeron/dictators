class_name Hex
extends RefCounted
## Pointy-top hex coordinates.
## Maps store cells in offset coordinates (odd-r): Vector2i(col, row), odd rows are
## shifted right by half a tile. Math uses axial coordinates Vector2i(q, r).
## See https://www.redblobgames.com/grids/hexagons/

const SQRT3: float = 1.7320508075688772

## The six axial directions, clockwise starting from east.
const DIRECTIONS: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 1),
	Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, -1),
]


static func offset_to_axial(cell: Vector2i) -> Vector2i:
	return Vector2i(cell.x - ((cell.y - (cell.y & 1)) >> 1), cell.y)


static func axial_to_offset(axial: Vector2i) -> Vector2i:
	return Vector2i(axial.x + ((axial.y - (axial.y & 1)) >> 1), axial.y)


static func axial_distance(a: Vector2i, b: Vector2i) -> int:
	var dq: int = a.x - b.x
	var dr: int = a.y - b.y
	return (absi(dq) + absi(dq + dr) + absi(dr)) >> 1


## Distance between offset cells on an unwrapped plane.
static func distance(a: Vector2i, b: Vector2i) -> int:
	return axial_distance(offset_to_axial(a), offset_to_axial(b))


## Neighbor of a cell in a direction 0..5 (offset coordinates, no bounds check).
static func neighbor(cell: Vector2i, dir: int) -> Vector2i:
	return axial_to_offset(offset_to_axial(cell) + DIRECTIONS[dir])


## Neighbors of a cell in offset coordinates (no bounds check).
static func neighbors(cell: Vector2i) -> Array[Vector2i]:
	var a: Vector2i = offset_to_axial(cell)
	var out: Array[Vector2i] = []
	for d: Vector2i in DIRECTIONS:
		out.append(axial_to_offset(a + d))
	return out


## Direction index 0..5 from a cell to an adjacent cell, or -1.
static func direction_to(from: Vector2i, to: Vector2i) -> int:
	var delta: Vector2i = offset_to_axial(to) - offset_to_axial(from)
	return DIRECTIONS.find(delta)


## All cells within radius (offset coordinates, unwrapped, no bounds check).
static func spiral(center: Vector2i, radius: int) -> Array[Vector2i]:
	var a: Vector2i = offset_to_axial(center)
	var out: Array[Vector2i] = []
	for dq: int in range(-radius, radius + 1):
		for dr: int in range(maxi(-radius, -dq - radius), mini(radius, -dq + radius) + 1):
			out.append(axial_to_offset(a + Vector2i(dq, dr)))
	return out


## Center of a cell in pixels; size is the distance from center to a corner.
static func to_pixel(cell: Vector2i, size: float) -> Vector2:
	var a: Vector2i = offset_to_axial(cell)
	return Vector2(size * SQRT3 * (a.x + a.y * 0.5), size * 1.5 * a.y)


## Cell under a point in pixels.
static func from_pixel(point: Vector2, size: float) -> Vector2i:
	var q: float = (SQRT3 / 3.0 * point.x - point.y / 3.0) / size
	var r: float = (2.0 / 3.0 * point.y) / size
	return axial_to_offset(axial_round(q, r))


static func axial_round(q: float, r: float) -> Vector2i:
	var s: float = -q - r
	var rq: float = roundf(q)
	var rr: float = roundf(r)
	var rs: float = roundf(s)
	var dq: float = absf(rq - q)
	var dr: float = absf(rr - r)
	var ds: float = absf(rs - s)
	if dq > dr and dq > ds:
		rq = -rr - rs
	elif dr > ds:
		rr = -rq - rs
	return Vector2i(int(rq), int(rr))


## Corners of a hexagon around a center.
static func corners(center: Vector2, size: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i: int in 6:
		var angle: float = deg_to_rad(60.0 * i - 30.0)
		pts.append(center + Vector2(cos(angle), sin(angle)) * size)
	return pts


## The two corners of the edge shared with the neighbor in direction dir.
static func edge(center: Vector2, size: float, dir: int) -> PackedVector2Array:
	# Direction 0 (east) is the edge between corners 0 (-30 deg) and 1 (+30 deg).
	var c: PackedVector2Array = corners(center, size)
	return PackedVector2Array([c[dir % 6], c[(dir + 1) % 6]])
