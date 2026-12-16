class_name HexMap
extends RefCounted
## A hex map in offset coordinates (see Hex), loaded from the JSON that
## tools/build_data builds from maps/**/*.yaml, or created by MapGenerator.
## Holds terrain, resources, rivers and tile improvements.

var name: String = ""
var source: String = ""
var width: int = 0
var height: int = 0
var wrap_x: bool = false
var terrain: PackedStringArray = PackedStringArray()
var resources: Dictionary = {}     # Vector2i -> resource id
var deposits: Dictionary = {}      # Vector2i -> { depth, amount } (amount -1 = renewable); see Deposits
var rivers: Dictionary = {}        # Vector2i -> Vector2i (downstream cell), or the cell itself at a mouth
var deltas: Dictionary = {}        # river mouth cell -> true: the river fans out into a delta
var improvements: Dictionary = {}  # Vector2i -> { layer -> improvement id }
## Base climate per cell (see Climate): temperature in deg C and humidity 0..100.
## Empty until Climate.ensure() fills them (maps made before climate existed).
var temperature: PackedFloat32Array = PackedFloat32Array()
var humidity: PackedFloat32Array = PackedFloat32Array()
## Soil id and fertility 0..100 of every cell (see LivingMap); empty until derived.
var soil: PackedStringArray = PackedStringArray()
var fertility: PackedFloat32Array = PackedFloat32Array()
## Volcanoes with their character: cell -> { freq: % a turn, power: 1..3 }.
## Volcano terrain on land; on water cells these are underwater volcanoes.
var volcanoes: Dictionary = {}
## Natural wonders: cell -> natural wonder id (several cells share one id).
var natural_wonders: Dictionary = {}
var _river_size: Dictionary = {}   # river cell -> river cells upstream incl. itself (cache)
## Cells changed since the renderer last looked (it redraws the cached map
## chunks around them). Anything that changes how a cell looks calls touch().
var changed_cells: Array[Vector2i] = []
var changed_all: bool = false
var starts: Array[Dictionary] = [] # { x, y, civ? }
var cities: Array[Dictionary] = [] # scenario cities { x, y, civ, name?, size? }
var units: Array[Dictionary] = []  # scenario units { x, y, civ, id }
var last_error: String = ""


static func from_file(path: String) -> HexMap:
	var m := HexMap.new()
	if not FileAccess.file_exists(path):
		push_error("Missing map %s. Run tools/build_data." % path)
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary or m.load_dict(parsed as Dictionary) != OK:
		push_error("Map %s: %s" % [path, m.last_error])
		return null
	return m


static func filled(w: int, h: int, terrain_id: String) -> HexMap:
	var m := HexMap.new()
	m.width = w
	m.height = h
	m.terrain.resize(w * h)
	m.terrain.fill(terrain_id)
	return m


func load_dict(d: Dictionary) -> Error:
	if str(d.get("grid", "hex")) != "hex":
		last_error = "only hex maps are supported"
		return ERR_INVALID_DATA
	name = str(d.get("name", ""))
	source = str(d.get("source", ""))
	width = int(d.get("width", 0))
	height = int(d.get("height", 0))
	wrap_x = bool(d.get("wrap_x", false))
	terrain = PackedStringArray(d.get("terrain", []) as Array)
	if terrain.size() != width * height:
		last_error = "%d cells, expected %d" % [terrain.size(), width * height]
		return ERR_INVALID_DATA
	resources.clear()
	deposits.clear()
	for r: Dictionary in d.get("resources", []):
		# Older maps and saves had the oasis as a desert resource; it is terrain now.
		if str(r["id"]) == "oasis":
			terrain[index_of(_cell(r))] = "oasis"
			continue
		resources[_cell(r)] = str(r["id"])
		if r.has("depth") or r.has("amount"):
			deposits[_cell(r)] = {"depth": int(r.get("depth", 0)), "amount": int(r.get("amount", -1))}
	improvements.clear()
	for r: Dictionary in d.get("improvements", []):
		set_improvement(_cell(r), str(r.get("layer", "")), str(r["id"]))
	rivers.clear()
	for path: Array in d.get("rivers", []):
		add_river(path)
	deltas.clear()
	for dc: Array in d.get("deltas", []):
		deltas[Vector2i(int(dc[0]), int(dc[1]))] = true
	starts.clear()
	for s: Dictionary in d.get("starts", []):
		starts.append(s)
	cities.clear()
	for s: Dictionary in d.get("cities", []):
		cities.append(s)
	units.clear()
	for s: Dictionary in d.get("units", []):
		units.append(s)
	temperature = PackedFloat32Array(d.get("temperature", []) as Array)
	humidity = PackedFloat32Array(d.get("humidity", []) as Array)
	if temperature.size() != width * height or humidity.size() != width * height:
		temperature = PackedFloat32Array()
		humidity = PackedFloat32Array()
	soil = PackedStringArray(d.get("soil", []) as Array)
	fertility = PackedFloat32Array(d.get("fertility", []) as Array)
	if soil.size() != width * height or fertility.size() != width * height:
		soil = PackedStringArray()
		fertility = PackedFloat32Array()
	natural_wonders.clear()
	for nw: Dictionary in d.get("natural_wonders", []):
		natural_wonders[Vector2i(int(nw["x"]), int(nw["y"]))] = str(nw["id"])
	volcanoes.clear()
	for v: Dictionary in d.get("volcanoes", []):
		volcanoes[Vector2i(int(v["x"]), int(v["y"]))] = {"freq": float(v.get("freq", 2)), "power": int(v.get("power", 1))}
	_river_size.clear()
	changed_all = true
	return OK


func has_soils() -> bool:
	return soil.size() == width * height and fertility.size() == width * height


func natural_wonder_list() -> Array:
	var out: Array = []
	for c: Vector2i in natural_wonders:
		out.append({"x": c.x, "y": c.y, "id": natural_wonders[c]})
	return out


func volcano_list() -> Array:
	var out: Array = []
	for c: Vector2i in volcanoes:
		out.append({"x": c.x, "y": c.y, "freq": snappedf(float(volcanoes[c]["freq"]), 0.1), "power": int(volcanoes[c]["power"])})
	return out


func has_climate() -> bool:
	return temperature.size() == width * height and humidity.size() == width * height


static func _rounded(values: PackedFloat32Array) -> Array:
	var out: Array = []
	out.resize(values.size())
	for i: int in values.size():
		out[i] = snappedf(values[i], 0.1)
	return out


## Serializes to the same shape as the built map JSON (used by saves and the editor).
func to_dict() -> Dictionary:
	var res: Array = []
	for c: Vector2i in resources:
		var entry: Dictionary = {"x": c.x, "y": c.y, "id": resources[c]}
		if deposits.has(c):
			entry["depth"] = int(deposits[c]["depth"])
			if int(deposits[c]["amount"]) >= 0:
				entry["amount"] = int(deposits[c]["amount"])
		res.append(entry)
	var imps: Array = []
	for c: Vector2i in improvements:
		var layers: Dictionary = improvements[c]
		for layer: String in layers:
			imps.append({"x": c.x, "y": c.y, "layer": layer, "id": layers[layer]})
	var d: Dictionary = {
		"format": 2, "grid": "hex", "name": name, "source": source,
		"width": width, "height": height, "wrap_x": wrap_x,
		"terrain": Array(terrain), "resources": res, "improvements": imps,
		"rivers": river_paths(), "deltas": _delta_list(), "starts": starts.duplicate(true),
		"cities": cities.duplicate(true), "units": units.duplicate(true),
	}
	if has_climate():
		d["temperature"] = _rounded(temperature)
		d["humidity"] = _rounded(humidity)
	if has_soils():
		d["soil"] = Array(soil)
		d["fertility"] = _rounded(fertility)
	if not volcanoes.is_empty():
		d["volcanoes"] = volcano_list()
	if not natural_wonders.is_empty():
		d["natural_wonders"] = natural_wonder_list()
	return d


func _delta_list() -> Array:
	var out: Array = []
	for c: Vector2i in deltas:
		out.append([c.x, c.y])
	return out


## River cells upstream of a cell including itself (1 at a source); 0 off rivers.
## Small values are mountain streams, large ones big rivers.
func river_size(cell: Vector2i) -> int:
	cell = wrap_cell(cell)
	if not rivers.has(cell):
		return 0
	if _river_size.size() != rivers.size():
		_count_river_sizes()
	return int(_river_size.get(cell, 1))


func _count_river_sizes() -> void:
	_river_size.clear()
	var pending: Dictionary = {}
	for cell: Vector2i in rivers:
		_river_size[cell] = 1
		pending[cell] = 0
	for cell2: Vector2i in rivers:
		var nxt: Vector2i = rivers[cell2]
		if nxt != cell2 and pending.has(nxt):
			pending[nxt] = int(pending[nxt]) + 1
	var ready: Array[Vector2i] = []
	for cell3: Vector2i in pending:
		if int(pending[cell3]) == 0:
			ready.append(cell3)
	while not ready.is_empty():
		var c: Vector2i = ready.pop_back()
		var n: Vector2i = rivers[c]
		if n == c or not rivers.has(n):
			continue
		_river_size[n] = int(_river_size[n]) + int(_river_size[c])
		pending[n] = int(pending[n]) - 1
		if int(pending[n]) == 0:
			ready.append(n)


## The water cell a river mouth runs into, or (-1, -1).
func mouth_water(cell: Vector2i) -> Vector2i:
	cell = wrap_cell(cell)
	if not rivers.has(cell):
		return Vector2i(-1, -1)
	var nxt: Vector2i = rivers[cell]
	if nxt != cell and in_bounds(nxt) and not is_land_index(index_of(nxt)):
		return nxt
	return Vector2i(-1, -1)


func _cell(d: Dictionary) -> Vector2i:
	return Vector2i(int(d["x"]), int(d["y"]))


func in_bounds(cell: Vector2i) -> bool:
	return cell.y >= 0 and cell.y < height and (wrap_x or (cell.x >= 0 and cell.x < width))


## Normalizes x on maps that wrap horizontally.
func wrap_cell(cell: Vector2i) -> Vector2i:
	return Vector2i(posmod(cell.x, width), cell.y) if wrap_x else cell


func index_of(cell: Vector2i) -> int:
	var c: Vector2i = wrap_cell(cell)
	return c.y * width + c.x


func cell_of(index: int) -> Vector2i:
	return Vector2i(index % width, index / width)


func size() -> int:
	return width * height


func terrain_at(cell: Vector2i) -> String:
	if not in_bounds(cell):
		return ""
	return terrain[index_of(cell)]


func set_terrain(cell: Vector2i, terrain_id: String) -> void:
	if in_bounds(cell):
		terrain[index_of(cell)] = terrain_id
		touch(cell)


## Marks a cell as changed for the renderer's cache.
func touch(cell: Vector2i) -> void:
	if changed_cells.size() < 4096:
		changed_cells.append(wrap_cell(cell))
	else:
		changed_all = true


func resource_at(cell: Vector2i) -> String:
	return resources.get(wrap_cell(cell), "")


func set_resource(cell: Vector2i, id: String) -> void:
	var c: Vector2i = wrap_cell(cell)
	if id.is_empty():
		resources.erase(c)
		deposits.erase(c)
	else:
		if resources.get(c, "") != id:
			deposits.erase(c)
		resources[c] = id
	touch(c)


func improvement_at(cell: Vector2i, layer: String) -> String:
	var layers: Dictionary = improvements.get(wrap_cell(cell), {})
	return layers.get(layer, "")


func improvements_at(cell: Vector2i) -> Dictionary:
	return improvements.get(wrap_cell(cell), {})


func set_improvement(cell: Vector2i, layer: String, id: String) -> void:
	var c: Vector2i = wrap_cell(cell)
	var layers: Dictionary = improvements.get(c, {})
	if id.is_empty():
		layers.erase(layer)
	else:
		layers[layer] = id
	if layers.is_empty():
		improvements.erase(c)
	else:
		improvements[c] = layers
	touch(c)


func has_river(cell: Vector2i) -> bool:
	return rivers.has(wrap_cell(cell))


## Adds a river path: a list of [x, y] cells, each flowing into the next.
func add_river(path: Array) -> void:
	_river_size.clear()
	for i: int in path.size():
		var p: Array = path[i]
		var cell: Vector2i = wrap_cell(Vector2i(int(p[0]), int(p[1])))
		touch(cell)
		if i + 1 < path.size():
			var n: Array = path[i + 1]
			rivers[cell] = wrap_cell(Vector2i(int(n[0]), int(n[1])))
		elif not rivers.has(cell) and is_land_index(index_of(cell)):
			rivers[cell] = cell


## Call after changing `rivers` directly: drops caches and redraws the map.
func rivers_changed() -> void:
	_river_size.clear()
	changed_all = true


func remove_river(cell: Vector2i) -> void:
	_river_size.clear()
	changed_all = true
	deltas.erase(wrap_cell(cell))
	rivers.erase(wrap_cell(cell))


## Rivers as paths (for saving). Every source cell starts a path.
func river_paths() -> Array:
	var has_inflow: Dictionary = {}
	for c: Vector2i in rivers:
		var nxt: Vector2i = rivers[c]
		if nxt != c:
			has_inflow[nxt] = true
	var out: Array = []
	var used: Dictionary = {}
	for c: Vector2i in rivers:
		if has_inflow.has(c):
			continue
		var path: Array = []
		var cur: Vector2i = c
		while true:
			path.append([cur.x, cur.y])
			used[cur] = true
			if not rivers.has(cur):
				break
			var nxt: Vector2i = rivers[cur]
			if nxt == cur or used.has(nxt):
				if nxt != cur and not rivers.has(nxt):
					path.append([nxt.x, nxt.y])
				break
			cur = nxt
		if path.size() == 1:
			path.append(path[0])
		out.append(path)
	# Loops (no source) are saved from any member.
	for c: Vector2i in rivers:
		if not used.has(c):
			out.append([[c.x, c.y], [(rivers[c] as Vector2i).x, (rivers[c] as Vector2i).y]])
			used[c] = true
	return out


## Land check by index; set by the owner of the terrain table (see World).
var land_lookup: Dictionary = {}


func is_land_index(index: int) -> bool:
	if land_lookup.is_empty():
		return terrain[index] != "ocean"
	return bool(land_lookup.get(terrain[index], false))


func distance(a: Vector2i, b: Vector2i) -> int:
	if not wrap_x:
		return Hex.distance(a, b)
	var best: int = Hex.distance(a, b)
	best = mini(best, Hex.distance(a, Vector2i(b.x + width, b.y)))
	best = mini(best, Hex.distance(a, Vector2i(b.x - width, b.y)))
	return best


func neighbors(cell: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for n: Vector2i in Hex.neighbors(cell):
		if in_bounds(n):
			out.append(wrap_cell(n))
	return out


## Cells within radius of center, wrapped and clipped to the map.
func cells_in_radius(center: Vector2i, radius: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c: Vector2i in Hex.spiral(center, radius):
		if in_bounds(c):
			out.append(wrap_cell(c))
	return out
