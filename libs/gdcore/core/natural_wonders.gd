class_name NaturalWonders
extends RefCounted
## Natural wonders (assets/objects/natural_wonders): unique places the generator
## puts on fitting terrain. Their tiles yield the wonder's own yields when worked
## (no improvements, no cities or districts), feed the land around them and
## reward the first civilization that sees them.


## Places every natural wonder the map has room for (generator).
static func place_all(map: HexMap, data: GameData, rng: RandomNumberGenerator) -> void:
	var list: Array = data.all("natural_wonders").duplicate()
	for i: int in range(list.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: Variant = list[i]
		list[i] = list[j]
		list[j] = tmp
	for nw: Dictionary in list:
		place(map, data, nw, rng)


## Tries to place one natural wonder; returns its cells (empty when no room).
static func place(map: HexMap, data: GameData, nw: Dictionary, rng: RandomNumberGenerator) -> Array[Vector2i]:
	var terrain: Array = nw.get("terrain", [])
	var size: int = int(nw.get("size", 1))
	var seeds: Array[Vector2i] = []
	for i: int in map.size():
		var c: Vector2i = map.cell_of(i)
		if terrain.has(map.terrain[i]) and _seed_ok(map, nw, c):
			seeds.append(c)
	for k: int in range(seeds.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, k)
		var t: Vector2i = seeds[k]
		seeds[k] = seeds[j]
		seeds[j] = t
	for s: Vector2i in seeds.slice(0, 200):
		var chain: Array[Vector2i] = [s]
		var seen: Dictionary = {s: true}
		var k2 := 0
		while chain.size() < size and k2 < chain.size():
			for n: Vector2i in map.neighbors(chain[k2]):
				var w: Vector2i = map.wrap_cell(n)
				if chain.size() >= size:
					break
				if map.in_bounds(w) and not seen.has(w) and terrain.has(map.terrain_at(w)) and not _near_other(map, w, str(nw["id"])):
					seen[w] = true
					chain.append(w)
			k2 += 1
		if chain.size() == size:
			for c2: Vector2i in chain:
				map.natural_wonders[c2] = str(nw["id"])
				map.set_resource(c2, "")
				map.improvements.erase(c2)
				map.touch(c2)
			return chain
	return []


static func _seed_ok(map: HexMap, nw: Dictionary, c: Vector2i) -> bool:
	if _near_other(map, c, str(nw["id"])):
		return false
	for st: Dictionary in map.starts:
		if map.distance(c, Vector2i(int(st["x"]), int(st["y"]))) < 3:
			return false
	var lat: Array = nw.get("latitude", [])
	if lat.size() == 2:
		var l: float = Climate.latitude(map, c)
		if l < float(lat[0]) or l > float(lat[1]):
			return false
	if bool(nw.get("river", false)) and not map.has_river(c):
		return false
	var near: Array = nw.get("near_terrain", [])
	var coastal: bool = bool(nw.get("coastal", false))
	var ok_near: bool = near.is_empty()
	var ok_coast: bool = not coastal
	for n: Vector2i in map.neighbors(c):
		var w: Vector2i = map.wrap_cell(n)
		if not map.in_bounds(w):
			continue
		if near.has(map.terrain_at(w)):
			ok_near = true
		if coastal and map.terrain_at(w) in ["ocean", "shallow_sea", "deep_ocean"]:
			ok_coast = true
	return ok_near and ok_coast


## Another natural wonder within 4 tiles.
static func _near_other(map: HexMap, c: Vector2i, own: String) -> bool:
	for w: Vector2i in map.natural_wonders:
		if map.natural_wonders[w] != own and map.distance(w, c) <= 4:
			return true
	return false


static func at(world: World, cell: Vector2i) -> String:
	return str(world.map.natural_wonders.get(world.map.wrap_cell(cell), ""))


static func def_at(world: World, cell: Vector2i) -> Dictionary:
	var id: String = at(world, cell)
	return {} if id.is_empty() else world.data.find("natural_wonders", id)


static func impassable(world: World, cell: Vector2i) -> bool:
	return bool(def_at(world, cell).get("impassable", false))


## Yields of a natural wonder tile for a player (with yields_tech when known).
static func tile_yields(world: World, cell: Vector2i, player: Player) -> Dictionary:
	var nw: Dictionary = def_at(world, cell)
	var out: Dictionary = {"food": 0, "shields": 0, "trade": 0}
	for y: String in nw.get("yields", {}):
		out[y] = int(out.get(y, 0)) + int(nw["yields"][y])
	var yt: Dictionary = nw.get("yields_tech", {})
	if not yt.is_empty() and player != null and player.knows(str(yt["tech"])):
		for y2: String in yt["yields"]:
			out[y2] = int(out.get(y2, 0)) + int(yt["yields"][y2])
	return out


## Yields natural wonders give a neighboring land tile (cached per map state).
static func neighbor_yields(world: World, cell: Vector2i) -> Dictionary:
	var m: HexMap = world.map
	if world._nw_near_key != m.natural_wonders.size():
		world._nw_near.clear()
		for c: Vector2i in m.natural_wonders:
			var id: String = str(m.natural_wonders[c])
			var nb: Dictionary = world.data.find("natural_wonders", id).get("neighbor_yields", {})
			if nb.is_empty():
				continue
			for n: Vector2i in m.neighbors(c):
				var w: Vector2i = m.wrap_cell(n)
				if not m.in_bounds(w) or str(m.natural_wonders.get(w, "")) == id:
					continue
				var per: Dictionary = world._nw_near.get(w, {})
				if per.has(id):
					continue
				per[id] = nb
				world._nw_near[w] = per
		world._nw_near_key = m.natural_wonders.size()
	var near: Dictionary = world._nw_near.get(m.wrap_cell(cell), {})
	if near.is_empty():
		return EMPTY
	var out: Dictionary = {}
	for id2: String in near:
		for y: String in near[id2]:
			out[y] = int(out.get(y, 0)) + int(near[id2][y])
	return out


const EMPTY: Dictionary = {}


## Called when a player sees new cells: rewards the first to find a wonder.
static func on_seen(world: World, p: Player, cells: PackedInt32Array) -> void:
	if p.barbarian or world.map.natural_wonders.is_empty():
		return
	for idx: int in cells:
		var c: Vector2i = world.map.cell_of(idx)
		var id: String = str(world.map.natural_wonders.get(c, ""))
		if id.is_empty() or p.seen_wonders.has(id):
			continue
		p.seen_wonders[id] = world.turn
		var first: bool = not world.wonder_finders.has(id)
		if first:
			world.wonder_finders[id] = p.id
			world.record(p.id, "hist_natural_wonder", [world.civ_key(p.id), "natural_wonders:" + id])
			var nw: Dictionary = world.data.find("natural_wonders", id)
			var reward: Dictionary = nw.get("discover", {})
			p.gold += int(reward.get("gold", 0))
			p.faith += int(reward.get("faith", 0))
			p.research_progress += int(reward.get("science", 0))
			p.civic_progress += int(reward.get("culture", 0))
		world.message(p.id, "msg_nw_first" if first else "msg_nw_found", ["natural_wonders:" + id])
		world.event.emit("natural_wonder", {"player": p.id, "id": id, "cell": c, "first": first})
