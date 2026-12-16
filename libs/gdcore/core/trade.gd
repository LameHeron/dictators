class_name Trade
extends RefCounted
## Resources a player holds, trade routes and plantations (rules.trade).
##
## A player holds a resource when a tile of its land has it, the player has
## discovered it and can extract it, or when one of its buildings makes it
## (manufactured resources such as microchips, core/industry.gd). Strategic resources are needed by some
## units and buildings; each kind of luxury makes citizens content in every city.
## Trade routes are opened by caravans and trade ships from their home city to
## another city; both cities earn gold every turn, and a route to a foreign city
## also shares the luxuries of both cities (and seedlings for plantations).


static func _r(world: World, key: String, default: Variant) -> Variant:
	return world.data.rule("trade." + key, default)


# ---------------------------------------------------------------- resources

## Cache key: changes when resources, routes, cities, the turn or the
## current player change (within that the answers stay the same).
static func _key(world: World) -> int:
	var built := 0   # producing buildings (core/industry.gd) change what a player holds
	for c: City in world.cities.values():
		built += c.buildings.size() * (c.owner + 3)
	return world.turn * 1000003 + world.current * 100003 + world.map.resources.size() * 1009 \
		+ world.trade_routes.size() * 101 + world.cities.size() * 7 + world.timers.size() * 13 + world.pipe_version * 7919 \
		+ built * 337 + world.treaties.size() * 53


static func _cached(world: World, what: String, pid: int, maker: Callable) -> Variant:
	var k: int = _key(world)
	if int(world._trade_cache.get("key", -1)) != k:
		world._trade_cache.clear()
		world._trade_cache["key"] = k
	var ck: String = "%s:%d" % [what, pid]
	if not world._trade_cache.has(ck):
		world._trade_cache[ck] = maker.call()
	return world._trade_cache[ck]


## Resources the player holds: id -> number of tiles on its land, plus units of
## manufactured resources its buildings make (core/industry.gd).
static func own_resources(world: World, pid: int) -> Dictionary:
	return _cached(world, "own", pid, func() -> Dictionary: return _own_resources(world, pid))


static func _own_resources(world: World, pid: int) -> Dictionary:
	var out: Dictionary = _tile_resources(world, pid)
	Industry.add_output(world, pid, out, imported(world, pid))
	return out


## Resources on the player's land only: id -> number of tiles.
## A city with a resource_stock building (industrial warehouse) counts each
## strategic deposit on its land twice.
static func _tile_resources(world: World, pid: int) -> Dictionary:
	var out: Dictionary = {}
	var stock: Dictionary = {}
	for city: City in world.cities_of(pid):
		for b: String in city.buildings:
			if bool(world.data.find("buildings", b).get("resource_stock", false)):
				stock[city.id] = true
	for c: Vector2i in world.map.resources:
		if world.owner_at(c) != pid:
			continue
		if world.map.improvement_at(c, "land").begins_with("plantation_") and world.timers.has(c):
			continue
		if not Deposits.yields_bonus(world, pid, c):
			continue
		var rid: String = world.map.resources[c]
		var n := 1
		if stock.has(world.tile_city_id(c)) and str(world.data.find("resources", rid).get("kind", "")) == "strategic":
			n = 2
		out[rid] = int(out.get(rid, 0)) + n
	return out


## Resources the player holds plus luxuries that come by foreign trade routes.
static func resources(world: World, pid: int) -> Dictionary:
	var out: Dictionary = own_resources(world, pid)
	for rid: String in imported(world, pid):
		if not out.has(rid):
			out[rid] = 0
	return out


## Luxuries reaching the player through its foreign trade routes (both ends).
static func imported(world: World, pid: int) -> Dictionary:
	return _cached(world, "imp", pid, func() -> Dictionary: return _imported(world, pid))


static func _imported(world: World, pid: int) -> Dictionary:
	var out: Dictionary = Diplomacy.resource_imports(world, pid)
	for prid: String in Pipelines.imported(world, pid):
		out[prid] = true
	for r: Dictionary in world.trade_routes:
		var a: City = world.city(int(r["from"]))
		var b: City = world.city(int(r["to"]))
		if a == null or b == null or a.owner == b.owner:
			continue
		var other: City = null
		if a.owner == pid:
			other = b
		elif b.owner == pid:
			other = a
		if other == null:
			continue
		for c: Vector2i in world.map.resources:
			if world.tile_city_id(c) == other.id:
				var rid: String = world.map.resources[c]
				if str(world.data.find("resources", rid).get("kind", "")) == "luxury":
					out[rid] = true
	return out


static func has_resource(world: World, pid: int, rid: String) -> bool:
	return own_resources(world, pid).has(rid) or imported(world, pid).has(rid)


## Strategic resources an item needs that the player does not hold.
static func missing(world: World, pid: int, item: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for rid: String in item.get("requires_resource", []):
		if not has_resource(world, pid, rid):
			out.append(rid)
	return out


## Distinct luxuries the player enjoys.
static func luxury_count(world: World, pid: int) -> int:
	return int(_cached(world, "lux", pid, func() -> int: return _luxury_count(world, pid)))


static func _luxury_count(world: World, pid: int) -> int:
	var n := 0
	for rid: String in resources(world, pid):
		if str(world.data.find("resources", rid).get("kind", "")) == "luxury":
			n += 1
	return n


## Content citizens every city of the player gets from luxuries.
static func luxury_content(world: World, pid: int) -> int:
	var per: int = int(_r(world, "luxuries_per_content", 1))
	return mini(int(_r(world, "luxury_content_max", 4)), luxury_count(world, pid) / maxi(1, per))


## Half the bonus when a crop's tile no longer has its climate.
static func crop_climate_ok(world: World, cell: Vector2i, rid: String) -> bool:
	var cl: Dictionary = world.data.find("resources", rid).get("climate", {})
	if cl.is_empty():
		return true
	var tr: Array = cl.get("temp", [])
	var t: float = Climate.temperature(world, cell)
	if tr.size() == 2 and (t < float(tr[0]) or t > float(tr[1])):
		return false
	var hr: Array = cl.get("humidity", [])
	var h: float = Climate.humidity(world, cell)
	return not (hr.size() == 2 and (h < float(hr[0]) or h > float(hr[1])))


# ---------------------------------------------------------------- plantations

## Whether a worker may lay this plantation here: free tile, fitting climate, a seedling.
static func can_plant(world: World, pid: int, cell: Vector2i, crop: String) -> bool:
	if not world.map.resource_at(cell).is_empty():
		return false
	if not crop_climate_ok(world, cell, crop):
		return false
	return has_resource(world, pid, crop)


## Plantation work done: the crop ripens after its turns.
static func plant(world: World, cell: Vector2i, imp_id: String) -> void:
	var crop: String = str(world.data.find("improvements", imp_id).get("plantation", ""))
	var turns: int = int((world.data.find("resources", crop).get("plantation", {}) as Dictionary).get("turns", 6))
	world.map.set_improvement(cell, "land", imp_id)
	world.timers[world.map.wrap_cell(cell)] = [world.turn + turns, "plantation", crop]


## A plantation ripens: the tile gets the crop.
static func ripen(world: World, cell: Vector2i, crop: String) -> void:
	if not world.map.improvement_at(cell, "land").begins_with("plantation_"):
		return
	world.map.set_resource(cell, crop)
	world.map.deposits[world.map.wrap_cell(cell)] = {"depth": 0, "amount": -1}
	var own: int = world.owner_at(cell)
	if own >= 0:
		world.player(own).discovered[world.map.wrap_cell(cell)] = true
		var c: City = world.city(world.tile_city_id(cell))
		world.message(own, "msg_plantation_ripe", [c.name if c != null else "", "resources:" + crop])
	world.event.emit("plantation", {"cell": cell, "crop": crop, "owner": own})


## Turns until a plantation ripens, or -1.
static func ripens_in(world: World, cell: Vector2i) -> int:
	var t: Array = world.timers.get(world.map.wrap_cell(cell), [])
	if t.size() < 2 or str(t[1]) != "plantation":
		return -1
	return maxi(0, int(t[0]) - world.turn)


# ---------------------------------------------------------------- trade routes

static func capacity(world: World, pid: int) -> int:
	var n: int = int(_r(world, "base_routes", 1))
	var per: Array = _r(world, "route_buildings", ["marketplace"])
	var per_d: Array = _r(world, "route_districts", ["harbor", "commercial"])
	for c: City in world.cities_of(pid):
		for b: String in per:
			if c.has_building(b):
				n += 1
		for d: String in per_d:
			if c.has_district(d):
				n += 1
	return n


static func routes_of(world: World, pid: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r: Dictionary in world.trade_routes:
		if int(r["owner"]) == pid:
			out.append(r)
	return out


## Why a trade unit cannot open a route from where it stands ("" when it can).
static func route_problem(world: World, u: Unit) -> String:
	if u == null or not world.has_ability(u, "trade_route"):
		return "no_unit"
	var dest: City = world.city_at(u.cell)
	var home: City = world.city(u.home_city)
	if dest == null:
		return "trade_no_city"
	if home == null or home.owner != u.owner:
		return "trade_no_home"
	if dest.id == home.id:
		return "trade_home"
	if world.player(u.owner).is_at_war(dest.owner):
		return "trade_war"
	for r: Dictionary in world.trade_routes:
		if int(r["from"]) == home.id and int(r["to"]) == dest.id:
			return "trade_exists"
	if routes_of(world, u.owner).size() >= capacity(world, u.owner):
		return "trade_full"
	if world.map.distance(home.cell, dest.cell) > int(_r(world, "max_distance", 24)):
		return "trade_far"
	return ""


static func can_open(world: World, u: Unit) -> bool:
	return route_problem(world, u).is_empty()


## Opens a route from the unit's home city to the city it stands in; the unit is
## used up. Land routes lay a dirt road along the way.
static func open_route(world: World, uid: int) -> bool:
	var u: Unit = world.unit(uid)
	if not can_open(world, u):
		return false
	var home: City = world.city(u.home_city)
	var dest: City = world.city_at(u.cell)
	var sea: bool = world.domain_of(u) == "sea"
	var route: Dictionary = {"from": home.id, "to": dest.id, "owner": u.owner, "sea": sea, "since": world.turn}
	world.trade_routes.append(route)
	if not sea:
		_lay_road(world, u, home.cell)
	world.remove_unit(uid)
	if dest.owner != u.owner:
		world.meet(u.owner, dest.owner)
	world.message(u.owner, "msg_route_opened", [home.name, dest.name])
	if dest.owner != u.owner:
		world.message(dest.owner, "msg_route_foreign", [world.civ_key(u.owner), dest.name])
	world.event.emit("trade_route", {"from": home.id, "to": dest.id, "owner": u.owner})
	world.changed.emit()
	return true


static func _lay_road(world: World, u: Unit, to: Vector2i) -> void:
	var road: String = str(_r(world, "road", "road"))
	var path: Array[Vector2i] = Pathfinder.find(world, u, to, 4000)
	var cells: Array[Vector2i] = [u.cell]
	cells.append_array(path)
	for c: Vector2i in cells:
		if not world.is_land(c) or world.city_at(c) != null or not world.map.improvement_at(c, "road").is_empty():
			continue
		if not (world.data.find("improvements", road).get("terrain", []) as Array).has(world.map.terrain_at(c)):
			continue
		world.map.set_improvement(c, "road", road)


## Gold a route brings each turn: { from: gold for the home city, to: gold for the destination }.
static func route_gold(world: World, r: Dictionary) -> Dictionary:
	var a: City = world.city(int(r["from"]))
	var b: City = world.city(int(r["to"]))
	if a == null or b == null:
		return {"from": 0, "to": 0}
	var dist: int = world.map.distance(a.cell, b.cell)
	var g_from: float = float(_r(world, "base_gold", 2)) + float(dist) / float(_r(world, "distance_per_gold", 4)) + float(b.size) / 3.0
	var g_to: float = 1.0 + float(a.size) / 4.0
	if a.owner != b.owner:
		g_from *= float(_r(world, "foreign_pct", 150)) / 100.0
	if bool(r.get("sea", false)):
		g_from *= float(_r(world, "sea_pct", 125)) / 100.0
	return {"from": int(g_from), "to": int(g_to)}


## Gold a city earns from all routes that start or end there.
static func city_gold(world: World, c: City) -> int:
	var g := 0
	for r: Dictionary in world.trade_routes:
		if int(r["from"]) == c.id:
			g += int(route_gold(world, r)["from"])
		elif int(r["to"]) == c.id:
			g += int(route_gold(world, r)["to"])
	return g


## Drops routes whose cities are gone, changed hands or whose owners went to war.
static func update_routes(world: World) -> void:
	for i: int in range(world.trade_routes.size() - 1, -1, -1):
		var r: Dictionary = world.trade_routes[i]
		var a: City = world.city(int(r["from"]))
		var b: City = world.city(int(r["to"]))
		var broken: bool = a == null or b == null or a.owner != int(r["owner"])
		if not broken and world.player(a.owner).is_at_war(b.owner):
			broken = true
		if broken:
			world.trade_routes.remove_at(i)
			world.message(int(r["owner"]), "msg_route_lost", [a.name if a != null else "?", b.name if b != null else "?"])
			world.event.emit("trade_route_lost", {"owner": int(r["owner"])})


## The best destination for a trade unit of this city: [city, gold] or [].
static func best_destination(world: World, u: Unit) -> Array:
	var home: City = world.city(u.home_city)
	if home == null:
		return []
	var best: City = null
	var best_g := -1
	var sea: bool = world.domain_of(u) == "sea"
	for c: City in world.cities.values():
		if c.id == home.id or world.player(u.owner).is_at_war(c.owner):
			continue
		if world.player(c.owner).barbarian:
			continue
		var dup := false
		for r: Dictionary in world.trade_routes:
			if int(r["from"]) == home.id and int(r["to"]) == c.id:
				dup = true
		if dup or world.map.distance(home.cell, c.cell) > int(_r(world, "max_distance", 24)):
			continue
		if sea and not world._is_coastal(c):
			continue
		var g: int = int(route_gold(world, {"from": home.id, "to": c.id, "sea": sea})["from"])
		if not world.player(u.owner).met.has(c.owner) and c.owner != u.owner:
			continue
		if g > best_g:
			best_g = g
			best = c
	return [] if best == null else [best, best_g]
