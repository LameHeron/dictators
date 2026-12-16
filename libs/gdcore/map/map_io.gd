class_name MapIO
extends RefCounted
## Writes a HexMap in the YAML map format of maps/**/*.yaml (see
## assets/schemas/map.schema.json). Reading goes through tools/build_data,
## which validates the YAML and produces the JSON the engine loads.

## Preferred one-character symbols for terrain ids in the rows section.
const PREFERRED: Dictionary = {
	"ocean": "~", "grassland": "g", "plains": "p", "desert": "d", "tundra": "t",
	"arctic": "a", "forest": "f", "jungle": "j", "swamp": "s", "hills": "h", "mountains": "m",
	"shallow_sea": ",", "deep_ocean": "=", "lake": "l", "oasis": "o", "steppe": "e", "taiga": "T",
	"palm_grove": "P", "canyon": "c", "volcano": "v", "snow_mountains": "M",
}
const FALLBACK: String = "bcekilnoqruvwxyz0123456789BCDEFGHIJKLMNOPQRSTUVWXYZ"


static func legend_for(map: HexMap) -> Dictionary:
	var used: Dictionary = {}
	for t: String in map.terrain:
		used[t] = true
	var legend: Dictionary = {}   # terrain id -> symbol
	var taken: Dictionary = {}
	for t2: String in used:
		var sym: String = PREFERRED.get(t2, "")
		if sym.is_empty() or taken.has(sym):
			sym = t2.substr(0, 1)
		if taken.has(sym):
			for ch: String in FALLBACK:
				if not taken.has(ch):
					sym = ch
					break
		legend[t2] = sym
		taken[sym] = true
	return legend


static func to_yaml(map: HexMap, comment: String = "") -> String:
	var lines: PackedStringArray = []
	if not comment.is_empty():
		for c: String in comment.split("\n"):
			lines.append("# " + c)
	lines.append("name: %s" % _quote(map.name))
	lines.append("width: %d" % map.width)
	lines.append("height: %d" % map.height)
	lines.append("grid: hex")
	lines.append("wrap_x: %s" % ("true" if map.wrap_x else "false"))
	var legend: Dictionary = legend_for(map)
	lines.append("legend:")
	for t: String in legend:
		lines.append("  %s: %s" % [_quote(legend[t]), t])
	lines.append("rows:")
	for y: int in map.height:
		var row := ""
		for x: int in map.width:
			row += str(legend[map.terrain[y * map.width + x]])
		lines.append("  - %s" % _quote(row))
	var res: Array = []
	for c2: Vector2i in map.resources:
		res.append([c2.y, c2.x, map.resources[c2]])
	res.sort()
	if not res.is_empty():
		lines.append("resources:")
		for r: Array in res:
			var extra := ""
			var dep: Dictionary = map.deposits.get(Vector2i(int(r[1]), int(r[0])), {})
			if not dep.is_empty():
				extra = ", depth: %d" % int(dep["depth"])
				if int(dep.get("amount", -1)) >= 0:
					extra += ", amount: %d" % int(dep["amount"])
			lines.append("  - { x: %d, y: %d, id: %s%s }" % [r[1], r[0], r[2], extra])
	var imps: Array = []
	for c3: Vector2i in map.improvements:
		var layers: Dictionary = map.improvements[c3]
		for layer: String in layers:
			imps.append([c3.y, c3.x, layers[layer]])
	imps.sort()
	if not imps.is_empty():
		lines.append("improvements:")
		for i: Array in imps:
			lines.append("  - { x: %d, y: %d, id: %s }" % [i[1], i[0], i[2]])
	var rivers: Array = map.river_paths()
	if not rivers.is_empty():
		lines.append("rivers:")
		for path: Array in rivers:
			var cells: PackedStringArray = []
			for p: Array in path:
				cells.append("[%d, %d]" % [int(p[0]), int(p[1])])
			lines.append("  - [%s]" % ", ".join(cells))
	if not map.deltas.is_empty():
		var ds: Array = []
		for dc: Vector2i in map.deltas:
			ds.append([dc.y, dc.x])
		ds.sort()
		lines.append("deltas:")
		for d: Array in ds:
			lines.append("  - [%d, %d]" % [d[1], d[0]])
	if not map.starts.is_empty():
		lines.append("starts:")
		for s: Dictionary in map.starts:
			if s.has("civ") and not str(s["civ"]).is_empty():
				lines.append("  - { x: %d, y: %d, civ: %s }" % [int(s["x"]), int(s["y"]), s["civ"]])
			else:
				lines.append("  - { x: %d, y: %d }" % [int(s["x"]), int(s["y"])])
	for key: String in ["cities", "units"]:
		var list: Array = map.get(key)
		if list.is_empty():
			continue
		lines.append("%s:" % key)
		for e: Dictionary in list:
			var parts: PackedStringArray = []
			for k: String in e:
				var v: Variant = e[k]
				parts.append("%s: %s" % [k, str(int(v)) if typeof(v) == TYPE_FLOAT else _quote(str(v))])
			lines.append("  - { %s }" % ", ".join(parts))
	if not map.natural_wonders.is_empty():
		lines.append("natural_wonders:")
		for nw: Dictionary in map.natural_wonder_list():
			lines.append("  - { x: %d, y: %d, id: %s }" % [int(nw["x"]), int(nw["y"]), nw["id"]])
	if not map.volcanoes.is_empty():
		lines.append("volcanoes:")
		for v: Dictionary in map.volcano_list():
			lines.append("  - { x: %d, y: %d, freq: %s, power: %d }" % [int(v["x"]), int(v["y"]), _num(float(v["freq"])), int(v["power"])])
	if map.has_soils():
		lines.append("soil: [   # per cell, row by row")
		for y3: int in map.height:
			var cells3: PackedStringArray = []
			for x3: int in map.width:
				cells3.append(map.soil[y3 * map.width + x3] if not map.soil[y3 * map.width + x3].is_empty() else "\"\"")
			lines.append("  %s%s" % [", ".join(cells3), "," if y3 < map.height - 1 else "]"])
	var keys2: Array[String] = []
	if map.has_climate():
		keys2.append_array(["temperature", "humidity"])
	if map.has_soils():
		keys2.append("fertility")
	if not keys2.is_empty():
		for key2: String in keys2:
			var values: PackedFloat32Array = map.get(key2)
			lines.append("%s: [   # per cell, row by row" % key2)
			for y2: int in map.height:
				var cells2: PackedStringArray = []
				for x2: int in map.width:
					cells2.append(_num(values[y2 * map.width + x2]))
				lines.append("  %s%s" % [", ".join(cells2), "," if y2 < map.height - 1 else "]"])
	return "\n".join(lines) + "\n"


static func _num(v: float) -> String:
	var r: float = snappedf(v, 0.1)
	return str(int(r)) if is_equal_approx(r, roundf(r)) else "%.1f" % r


static func _quote(s: String) -> String:
	return "\"%s\"" % s.replace("\\", "\\\\").replace("\"", "\\\"")


static func save_yaml(map: HexMap, abs_path: String, comment: String = "") -> Error:
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var f := FileAccess.open(abs_path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(to_yaml(map, comment))
	return OK


## Fills the map's terrain with flood fill from a cell (same terrain, connected).
static func flood_fill(map: HexMap, start: Vector2i, terrain_id: String) -> Array[Vector2i]:
	var changed: Array[Vector2i] = []
	var target: String = map.terrain_at(start)
	if target == terrain_id or target.is_empty():
		return changed
	var queue: Array[Vector2i] = [map.wrap_cell(start)]
	var seen: Dictionary = {queue[0]: true}
	while not queue.is_empty():
		var c: Vector2i = queue.pop_back()
		map.set_terrain(c, terrain_id)
		changed.append(c)
		for n: Vector2i in map.neighbors(c):
			if not seen.has(n) and map.terrain_at(n) == target:
				seen[n] = true
				queue.append(n)
	return changed
