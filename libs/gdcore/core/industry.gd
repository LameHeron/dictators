class_name Industry
extends RefCounted
## Manufactured resources (rules.industry): resources that are never on the map
## but are made by buildings with `produces_resource`, such as silicon wafers
## (from quartz) and microchips (from wafers).
##
## A producing building works while its owner holds every resource in its
## `requires_resource` (own deposits, its own output, deals or pipelines), so
## chains resolve in order: quartz -> wafers -> chips. A city with enough energy
## makes powered_output units instead of output. The units only count how much
## a civilization makes (deals, the trade screen); like iron or oil, holding at
## least one unit is what lets it build the units and buildings that need it.
## Trade.own_resources adds this output, so deals and every requires_resource
## check treat manufactured resources like any other.


static func _ri(world: World, key: String, default: int) -> int:
	return world.data.rule_int("industry." + key, default)


## Whether a resource is made by buildings instead of found on the map.
static func is_manufactured(world: World, rid: String) -> bool:
	return str(world.data.find("resources", rid).get("kind", "")) == "manufactured"


## Building definitions that make this resource.
static func producers(world: World, rid: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for b: Dictionary in world.data.all("buildings"):
		if str(b.get("produces_resource", "")) == rid:
			out.append(b)
	return out


## Inputs of a producing building: its requires_resource without its own product.
static func inputs(bd: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var product: String = str(bd.get("produces_resource", ""))
	for rid: String in bd.get("requires_resource", []):
		if rid != product:
			out.append(rid)
	return out


## Units one building makes in this city per turn (input check aside).
static func amount(world: World, c: City) -> int:
	if world.city_powered(c):
		return _ri(world, "powered_output", 2)
	return _ri(world, "output", 1)


## Adds the player's manufactured output to `held` (resource id -> units held
## from tiles), resolving chains: a building only works once all its inputs are
## held or `imported` has them. Returns the per-city facts:
## [ { city, building, resource, amount, missing: [ids] } ].
static func add_output(world: World, pid: int, held: Dictionary, imported: Dictionary) -> Array[Dictionary]:
	var plants: Array[Array] = []
	for c: City in world.cities_of(pid):
		for bid: String in c.buildings:
			var bd: Dictionary = world.data.find("buildings", bid)
			if not str(bd.get("produces_resource", "")).is_empty():
				plants.append([c, bd])
	var facts: Array[Dictionary] = []
	if plants.is_empty():
		return facts
	var working: Dictionary = {}   # plant index -> true
	var changed := true
	while changed:
		changed = false
		for i: int in plants.size():
			if working.has(i):
				continue
			var ok := true
			for rid: String in inputs(plants[i][1]):
				if not held.has(rid) and not imported.has(rid):
					ok = false
					break
			if ok:
				working[i] = true
				var product: String = str(plants[i][1]["produces_resource"])
				held[product] = int(held.get(product, 0)) + amount(world, plants[i][0])
				changed = true
	for i2: int in plants.size():
		var c2: City = plants[i2][0]
		var bd2: Dictionary = plants[i2][1]
		var missing: Array[String] = []
		if not working.has(i2):
			for rid2: String in inputs(bd2):
				if not held.has(rid2) and not imported.has(rid2):
					missing.append(rid2)
		facts.append({"city": c2.id, "building": str(bd2["id"]), "resource": str(bd2["produces_resource"]),
			"amount": amount(world, c2) if working.has(i2) else 0, "missing": missing, "powered": world.city_powered(c2)})
	return facts


## What the player's producing buildings make now (see add_output), cached with Trade.
static func plants(world: World, pid: int) -> Array:
	return Trade._cached(world, "plants", pid, func() -> Array:
		var held: Dictionary = Trade._tile_resources(world, pid)
		return add_output(world, pid, held, Trade.imported(world, pid)))


## The facts of plants in one city (for the city screen).
static func city_plants(world: World, c: City) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f: Dictionary in plants(world, c.owner):
		if int(f["city"]) == c.id:
			out.append(f)
	return out


## Units of a resource the player manufactures per turn.
static func output_of(world: World, pid: int, rid: String) -> int:
	var n := 0
	for f: Dictionary in plants(world, pid):
		if str(f["resource"]) == rid:
			n += int(f["amount"])
	return n


## Cities of the player that hold a working producer of this resource.
static func cities_making(world: World, pid: int, rid: String) -> int:
	var seen: Dictionary = {}
	for f: Dictionary in plants(world, pid):
		if str(f["resource"]) == rid and int(f["amount"]) > 0:
			seen[int(f["city"])] = true
	return seen.size()


## For the AI: a producing building this city should make, or "".
## It builds one producer of each manufactured resource the player lacks and
## can feed, preferring the start of a chain (wafers before chips).
static func ai_producer(world: World, c: City) -> String:
	var held: Dictionary = Trade.resources(world, c.owner)
	for r: Dictionary in world.data.all("resources"):
		var rid: String = r["id"]
		if str(r.get("kind", "")) != "manufactured" or held.has(rid):
			continue
		var started := false
		for o: City in world.cities_of(c.owner):
			for bd: Dictionary in producers(world, rid):
				if o.has_building(str(bd["id"])) or (o.production.get("kind", "") == "building" and o.production.get("id", "") == str(bd["id"])):
					started = true
		if started:
			continue
		for bd2: Dictionary in producers(world, rid):
			if world.can_produce(c, "building", str(bd2["id"])):
				return str(bd2["id"])
	return ""


## For the AI: a producing building the player could feed (tech known, inputs
## held) but that no city has or is making yet, so the biggest city should get
## it ready; "" if none. ai_prerequisite() says what that city needs first.
static func ai_wanted(world: World, pid: int) -> String:
	var p: Player = world.player(pid)
	var held: Dictionary = Trade.resources(world, pid)
	for r: Dictionary in world.data.all("resources"):
		var rid: String = r["id"]
		if str(r.get("kind", "")) != "manufactured" or held.has(rid):
			continue
		for bd: Dictionary in producers(world, rid):
			var bid: String = str(bd["id"])
			var tech: String = str(bd.get("requires_tech", ""))
			if not tech.is_empty() and not p.knows(tech):
				continue
			var fed := true
			for inp: String in inputs(bd):
				if not held.has(inp):
					fed = false
			if not fed:
				continue
			var started := false
			for o: City in world.cities_of(pid):
				if o.has_building(bid) or (o.production.get("kind", "") == "building" and o.production.get("id", "") == bid):
					started = true
			if not started:
				return bid
	return ""


## What city `c` must build before it can make building `bid`: ["district", id],
## ["building", id] or [] when nothing it can start now.
static func ai_prerequisite(world: World, c: City, bid: String) -> Array:
	var bd: Dictionary = world.data.find("buildings", bid)
	var dist: String = str(bd.get("district", "city_center"))
	if dist != "city_center" and not c.has_district(dist):
		return ["district", dist] if world.can_produce(c, "district", dist) else []
	var req: String = str(bd.get("requires_building", ""))
	while not req.is_empty() and not c.has_building(req):
		if world.can_produce(c, "building", req):
			return ["building", req]
		req = str(world.data.find("buildings", req).get("requires_building", ""))
	return []
