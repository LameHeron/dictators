class_name Megaprojects
extends RefCounted
## Grand architectural projects and demolishing buildings (rules.megaprojects).
##
## A megaproject is a building with a `megaproject: {sites: [...]}` block. It
## stands in the center of a city that matters: the capital, a science city (a
## campus with at least science_buildings buildings) or a culture city (a theater
## district with at least culture_buildings buildings). Each one is built once per
## civilization and a city holds at most per_city of them. They bring no gold,
## science or production, only culture, content citizens and state support
## (loyalty), and they cost heavy gold upkeep.
##
## Any ordinary building may be demolished to save its upkeep: the owner gets
## demolish_refund_pct of its cost back. Wonders, the palace, space projects and
## buildings that another building of the city needs stay. Tearing down a
## megaproject costs the city demolish_support points of state support.


static func _ri(world: World, key: String, default: int) -> int:
	return world.data.rule_int("megaprojects." + key, default)


static func is_megaproject(bd: Dictionary) -> bool:
	return bd.has("megaproject")


## Sites a megaproject may stand in: some of "capital", "science", "culture".
static func sites_of(bd: Dictionary) -> Array:
	return (bd.get("megaproject", {}) as Dictionary).get("sites", [])


## Buildings of the city that belong to a district.
static func buildings_in(world: World, c: City, district_id: String) -> int:
	var n := 0
	for bid: String in c.buildings:
		if str(world.data.find("buildings", bid).get("district", "city_center")) == district_id:
			n += 1
	return n


## What kind of significant city this is: some of "capital", "science", "culture".
static func city_kinds(world: World, c: City) -> Array[String]:
	var out: Array[String] = []
	if c.has_building(world.palace_id()):
		out.append("capital")
	if c.has_district("campus") and buildings_in(world, c, "campus") >= _ri(world, "science_buildings", 2):
		out.append("science")
	if c.has_district("theater") and buildings_in(world, c, "theater") >= _ri(world, "culture_buildings", 2):
		out.append("culture")
	return out


## Megaprojects standing in a city.
static func count_in(world: World, c: City) -> int:
	var n := 0
	for bid: String in c.buildings:
		if is_megaproject(world.data.find("buildings", bid)):
			n += 1
	return n


## True when the player has this megaproject anywhere, or is building it.
static func owned(world: World, pid: int, bid: String, except: City = null) -> bool:
	for c: City in world.cities_of(pid):
		if c.has_building(bid):
			return true
		if c != except and c.production.get("kind", "") == "building" and str(c.production.get("id", "")) == bid:
			return true
	return false


## Why the city cannot host this megaproject now ("" when it can). Technology,
## resources and the like are checked by World.can_produce.
static func site_problem(world: World, c: City, bd: Dictionary) -> String:
	var kinds: Array[String] = city_kinds(world, c)
	var fits := false
	for s: Variant in sites_of(bd):
		if kinds.has(str(s)):
			fits = true
	if not fits:
		return "mega_no_site"
	if count_in(world, c) >= _ri(world, "per_city", 2):
		return "mega_city_full"
	if owned(world, c.owner, str(bd.get("id", "")), c):
		return "mega_have"
	return ""


## Megaprojects of the data the player knows the technology for, with the reason
## each cannot go in this city ("" when it can): [ { id, problem } ].
static func options(world: World, c: City) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var p: Player = world.player(c.owner)
	for bd: Dictionary in world.data.all("buildings"):
		if not is_megaproject(bd) or c.has_building(str(bd["id"])):
			continue
		var tech: String = str(bd.get("requires_tech", ""))
		if not tech.is_empty() and not p.knows(tech):
			continue
		out.append({"id": str(bd["id"]), "problem": site_problem(world, c, bd)})
	return out


# --- Demolishing ---------------------------------------------------------------

## Why a building cannot be demolished ("" when it can).
static func demolish_problem(world: World, c: City, bid: String) -> String:
	if c == null or not c.has_building(bid):
		return "demolish_missing"
	var bd: Dictionary = world.data.find("buildings", bid)
	if bool(bd.get("wonder", false)) or bool(bd.get("project", false)):
		return "demolish_wonder"
	if bool(bd.get("capital", false)):
		return "demolish_palace"
	if not needed_by(world, c, bid).is_empty():
		return "demolish_needed"
	return ""


## The building another building of the city needs this one for ("" if none).
static func needed_by(world: World, c: City, bid: String) -> String:
	for other: String in c.buildings:
		if other != bid and str(world.data.find("buildings", other).get("requires_building", "")) == bid:
			return other
	return ""


## Gold the owner gets back for demolishing the building.
static func refund(world: World, bid: String) -> int:
	return GameData.int_of(world.data.find("buildings", bid), "cost") * _ri(world, "demolish_refund_pct", 20) / 100


## Tears a building down. Returns false when it may not be demolished.
static func demolish(world: World, c: City, bid: String) -> bool:
	if not demolish_problem(world, c, bid).is_empty():
		return false
	var bd: Dictionary = world.data.find("buildings", bid)
	var p: Player = world.player(c.owner)
	c.buildings.erase(bid)
	var back: int = refund(world, bid)
	p.gold += back
	if is_megaproject(bd):
		c.support = clampi(c.support - _ri(world, "demolish_support", 10), 0, 100)
	# Specialist slots of the building go with it.
	var slots: Dictionary = Economy.specialist_slots(world, c)
	for k: String in c.specialists.keys():
		c.specialists[k] = mini(int(c.specialists[k]), int(slots.get(k, 0)))
		if int(c.specialists[k]) <= 0:
			c.specialists.erase(k)
	world._trade_cache.clear()
	world._after_size_change(c)
	world.message(c.owner, "msg_demolished", [c.name, "buildings:" + bid, back])
	world.event.emit("demolished", {"city": c.id, "id": bid, "owner": c.owner, "refund": back})
	return true


# --- AI -------------------------------------------------------------------------

## A megaproject the AI may start in this city: only with a full treasury and a
## positive income, the cheapest one that fits.
static func ai_pick(world: World, c: City) -> String:
	var p: Player = world.player(c.owner)
	if p.gold < _ri(world, "ai_min_gold", 150):
		return ""
	var best := ""
	var best_cost := 1 << 30
	for o: Dictionary in options(world, c):
		if not str(o["problem"]).is_empty() or not world.can_produce(c, "building", str(o["id"])):
			continue
		var cost: int = GameData.int_of(world.data.find("buildings", str(o["id"])), "cost")
		if cost < best_cost:
			best = str(o["id"])
			best_cost = cost
	return best
