class_name PowerGrid
extends RefCounted
## Power plants on map tiles and the power-line grid (rules.power_grid).
##
## A power plant is any tile improvement with `power` (wind farms, solar
## plants, tidal plants, nuclear stations). Plants on the `power` layer share
## the tile with a farm or a mine. A plant belongs to the owner of its tile or,
## on unowned land, to the player who built it (world.plant_owner).
##
## Power lines (layer power_line) join into grids. A plant joins the grid it
## stands on or touches; a city joins every grid that touches its center or one
## of its districts. The energy of a player's plants on a grid is shared among
## that player's cities on the grid: first to cover each city's shortage, then
## evenly. A plant on no grid feeds the city whose land it stands on (as before
## the grid existed); off city land and off the grid it feeds nobody.

const LINE: String = "power_line"


static func _ri(world: World, key: String, default: int) -> int:
	return int(world.data.rule("power_grid." + key, default))


## Energy of the plant on a cell (0 when there is none).
static func plant_power(world: World, cell: Vector2i) -> int:
	var best := 0
	var tid: String = world.map.terrain_at(cell)
	var layers: Dictionary = world.map.improvements_at(cell)
	for layer: String in layers:
		var imp: Dictionary = world.data.find("improvements", str(layers[layer]))
		var pw: int = GameData.int_of(imp, "power")
		var by: Dictionary = imp.get("power_by_terrain", {})
		if by.has(tid):
			pw = int(by[tid])
		best += maxi(0, pw)
	return best


static func plant_owner(world: World, cell: Vector2i) -> int:
	var own: int = world.owner_at(cell)
	if own >= 0:
		return own
	return int(world.plant_owner.get(world.map.wrap_cell(cell), -1))


static func _key(world: World) -> int:
	return world.turn * 1000003 + world.pipe_version * 1009 + world.cities.size() * 7 \
		+ world.map.improvements.size() * 13 + world.plant_owner.size() * 31


## Energy every city gets from plants: { city id -> energy }, plus per-grid
## facts for the energy screen: grids -> [ { cities: [ids], plants: n, power: n } ].
static func flows(world: World) -> Dictionary:
	var k: int = _key(world)
	if int(world._grid_cache.get("key", -1)) != k:
		world._grid_cache.clear()
		world._grid_cache["key"] = k
		world._grid_cache["flows"] = _compute(world)
	return world._grid_cache["flows"]


static func _compute(world: World) -> Dictionary:
	var out: Dictionary = {"city": {}, "grids": [], "on_grid": {}}
	var map: HexMap = world.map
	# Label connected line cells.
	var comp: Dictionary = {}
	var n := 0
	for cell: Vector2i in map.improvements:
		if comp.has(cell) or map.improvement_at(cell, LINE).is_empty():
			continue
		var stack: Array[Vector2i] = [cell]
		comp[cell] = n
		while not stack.is_empty():
			var c: Vector2i = stack.pop_back()
			for nb: Vector2i in map.neighbors(c):
				var w: Vector2i = map.wrap_cell(nb)
				if map.in_bounds(w) and not comp.has(w) and not map.improvement_at(w, LINE).is_empty():
					comp[w] = n
					stack.append(w)
		n += 1
	var parent: Dictionary = {}
	for i: int in n:
		parent["g%d" % i] = "g%d" % i
	var city_ids: Array = world.cities.keys()
	city_ids.sort()
	for cid: int in city_ids:
		var city: City = world.cities[cid]
		var ck: String = "c%d" % cid
		parent[ck] = ck
		var cells: Array[Vector2i] = [city.cell]
		for dc: Vector2i in city.districts:
			cells.append(dc)
		for cc: Vector2i in cells:
			for nb2: Vector2i in map.neighbors(cc):
				var w2: Vector2i = map.wrap_cell(nb2)
				if comp.has(w2):
					Pipelines._union(parent, ck, "g%d" % int(comp[w2]))
	# Plants: on a line or next to one joins that grid.
	var pooled: Dictionary = {}   # group -> { pid -> energy }
	var local: Dictionary = {}    # city id -> energy from plants off the grid
	var plants_in: Dictionary = {}
	for pc: Vector2i in map.improvements:
		var pw: int = plant_power(world, pc)
		if pw <= 0:
			continue
		var own: int = plant_owner(world, pc)
		if own < 0:
			continue
		var g := ""
		if comp.has(pc):
			g = Pipelines._find(parent, "g%d" % int(comp[pc]))
		else:
			for nb3: Vector2i in map.neighbors(pc):
				var w3: Vector2i = map.wrap_cell(nb3)
				if comp.has(w3):
					g = Pipelines._find(parent, "g%d" % int(comp[w3]))
					break
		if g.is_empty():
			var cid2: int = world.tile_city_id(pc)
			var owner_city: City = world.city(cid2)
			if owner_city != null and owner_city.owner == own:
				local[cid2] = int(local.get(cid2, 0)) + pw
			continue
		out["on_grid"][pc] = g
		if not pooled.has(g):
			pooled[g] = {}
		pooled[g][own] = int(pooled[g].get(own, 0)) + pw
		plants_in[g] = int(plants_in.get(g, 0)) + 1
	for lc: int in local:
		out["city"][lc] = int(local[lc])
	# Share each grid's energy among the owner's cities on it.
	var group_cities: Dictionary = {}
	for cid3: int in city_ids:
		var g2: String = Pipelines._find(parent, "c%d" % cid3)
		if not group_cities.has(g2):
			group_cities[g2] = []
		(group_cities[g2] as Array).append(cid3)
	for g3: String in pooled:
		var members: Array = group_cities.get(g3, [])
		var total := 0
		for pid: int in pooled[g3]:
			var mine: Array[int] = Pipelines._owned(world, members, pid)
			var energy: int = int(pooled[g3][pid])
			total += energy
			if mine.is_empty():
				continue
			var need: Dictionary = {}
			for cid4: int in mine:
				var c4: City = world.city(cid4)
				var base: Array = world.base_power(c4)
				need[cid4] = int(base[1]) - int(base[0]) - int(out["city"].get(cid4, 0))
			for e: int in energy:
				var best: int = mine[0]
				for cid5: int in mine:
					if int(need[cid5]) > int(need[best]):
						best = cid5
				need[best] = int(need[best]) - 1
				out["city"][best] = int(out["city"].get(best, 0)) + 1
		out["grids"].append({"cities": members, "plants": int(plants_in.get(g3, 0)), "power": total})
	return out


## Energy a city gets from power plants on tiles (its own land and the grid).
static func city_power(world: World, c: City) -> int:
	return int((flows(world)["city"] as Dictionary).get(c.id, 0))


## Whether a plant on this cell is linked to a grid.
static func on_grid(world: World, cell: Vector2i) -> bool:
	return (flows(world)["on_grid"] as Dictionary).has(world.map.wrap_cell(cell))


## Records who built a plant (plants on unowned land keep their builder).
static func on_built(world: World, cell: Vector2i, imp: Dictionary, pid: int) -> void:
	if GameData.int_of(imp, "power") > 0 or imp.has("power_by_terrain"):
		world.plant_owner[world.map.wrap_cell(cell)] = pid
	world.pipe_version += 1


# ---------------------------------------------------------------- AI

## The best power plant a worker can put on a cell for a city short of energy
## ("" when the city has enough or nothing fits).
static func ai_plant(world: World, probe: Unit, cell: Vector2i) -> String:
	var wc: City = world.city(world.tile_city_id(cell))
	if wc == null:
		return ""
	var pw: Array = world.city_power(wc)
	if int(pw[1]) <= int(pw[0]):
		return ""
	var best := ""
	var best_pw := 0
	for imp: Dictionary in world.data.all("improvements"):
		var id: String = str(imp["id"])
		if not world.map.improvement_at(cell, str(imp["layer"])).is_empty():
			continue
		var p: int = GameData.int_of(imp, "power")
		var by: Dictionary = imp.get("power_by_terrain", {})
		p = int(by.get(world.map.terrain_at(cell), p))
		if p > best_pw and world.can_build_improvement(probe, id):
			best = id
			best_pw = p
	return best


# ---------------------------------------------------------------- save

static func to_list(world: World) -> Array:
	var out: Array = []
	for c: Vector2i in world.plant_owner:
		out.append([c.x, c.y, int(world.plant_owner[c])])
	return out


static func load_list(world: World, list: Array) -> void:
	for e: Array in list:
		world.plant_owner[Vector2i(int(e[0]), int(e[1]))] = int(e[2])
