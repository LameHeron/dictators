class_name City
extends RefCounted
## A city: center tile, worked tiles, districts on their own tiles, buildings,
## specialists, food and production stores, culture and religion.

var id: int = 0
var name: String = ""
var owner: int = -1
var original_owner: int = -1
var cell: Vector2i = Vector2i.ZERO
var size: int = 1
var food: int = 0
var shields: int = 0
## Current production: { kind: "unit" | "building" | "district", id: String, cell?: Vector2i }.
var production: Dictionary = {}
var buildings: Array[String] = []
var districts: Dictionary = {}     # Vector2i -> district id ("wonder" on a wonder's tile)
var wonder_tiles: Dictionary = {}
var queue: Array[Dictionary] = []  # what to build next: { kind, id, cell? }  # Vector2i -> building id of the wonder standing there
var worked: Array[Vector2i] = []   # tiles worked by citizens (never the center)
var specialists: Dictionary = {}   # specialist id -> count
var culture: int = 0
var border_radius: int = 1
var religion: String = ""
var pressure: Dictionary = {}      # religion id -> accumulated pressure
var founded_turn: int = 0
var disorder: bool = false
var auto_assign: bool = true       # the governor reassigns citizens when the city changes
var support: int = 60              # state support 0..100 (see Support)
var unrest_turns: int = 0          # turns in a row below the revolt threshold
var captured_turn: int = -100      # turn the city last changed hands
var support_info: Dictionary = {}  # last target breakdown, not saved


func has_building(building_id: String) -> bool:
	return buildings.has(building_id)


func has_district(district_id: String) -> bool:
	return districts.values().has(district_id)


func district_cell(district_id: String) -> Vector2i:
	for c: Vector2i in districts:
		if districts[c] == district_id:
			return c
	return Vector2i(-1, -1)


func specialist_count() -> int:
	var n := 0
	for k: String in specialists:
		n += int(specialists[k])
	return n


## Citizens not working a tile and not assigned as specialists.
func idle_citizens() -> int:
	return maxi(0, size - worked.size() - specialist_count())


func to_dict() -> Dictionary:
	var dist: Array = []
	for c: Vector2i in districts:
		dist.append({"x": c.x, "y": c.y, "id": districts[c]})
	var work: Array = []
	for c: Vector2i in worked:
		work.append([c.x, c.y])
	var prod: Dictionary = production.duplicate()
	if prod.has("cell"):
		var pc: Vector2i = prod["cell"]
		prod["cell"] = [pc.x, pc.y]
	return {
		"id": id, "name": name, "owner": owner, "original_owner": original_owner,
		"x": cell.x, "y": cell.y, "size": size, "food": food, "shields": shields,
		"production": prod, "buildings": Array(buildings), "districts": dist, "worked": work,
		"specialists": specialists.duplicate(), "culture": culture, "border_radius": border_radius,
		"religion": religion, "pressure": pressure.duplicate(), "founded_turn": founded_turn,
		"disorder": disorder, "auto_assign": auto_assign,
		"support": support, "unrest_turns": unrest_turns, "captured_turn": captured_turn,
		"wonder_tiles": _wonder_list(), "queue": _queue_list(),
	}


func _queue_list() -> Array:
	var out: Array = []
	for q: Dictionary in queue:
		var d: Dictionary = q.duplicate()
		if d.has("cell"):
			d["cell"] = [(d["cell"] as Vector2i).x, (d["cell"] as Vector2i).y]
		out.append(d)
	return out


func _wonder_list() -> Array:
	var out: Array = []
	for c: Vector2i in wonder_tiles:
		out.append([c.x, c.y, wonder_tiles[c]])
	return out


static func from_dict(d: Dictionary) -> City:
	var c := City.new()
	c.id = int(d["id"])
	c.name = str(d["name"])
	c.owner = int(d["owner"])
	c.original_owner = int(d.get("original_owner", c.owner))
	c.cell = Vector2i(int(d["x"]), int(d["y"]))
	c.size = int(d.get("size", 1))
	c.food = int(d.get("food", 0))
	c.shields = int(d.get("shields", 0))
	var prod: Dictionary = (d.get("production", {}) as Dictionary).duplicate()
	if prod.has("cell"):
		var pc: Array = prod["cell"]
		prod["cell"] = Vector2i(int(pc[0]), int(pc[1]))
	c.production = prod
	for b: String in d.get("buildings", []):
		c.buildings.append(b)
	for dd: Dictionary in d.get("districts", []):
		c.districts[Vector2i(int(dd["x"]), int(dd["y"]))] = str(dd["id"])
	for w: Array in d.get("worked", []):
		c.worked.append(Vector2i(int(w[0]), int(w[1])))
	for q: Dictionary in d.get("queue", []):
		var qd: Dictionary = q.duplicate()
		if qd.has("cell"):
			qd["cell"] = Vector2i(int(qd["cell"][0]), int(qd["cell"][1]))
		c.queue.append(qd)
	for wt: Array in d.get("wonder_tiles", []):
		c.wonder_tiles[Vector2i(int(wt[0]), int(wt[1]))] = str(wt[2])
	for k: String in (d.get("specialists", {}) as Dictionary):
		c.specialists[k] = int(d["specialists"][k])
	c.culture = int(d.get("culture", 0))
	c.border_radius = int(d.get("border_radius", 1))
	c.religion = str(d.get("religion", ""))
	for k: String in (d.get("pressure", {}) as Dictionary):
		c.pressure[k] = int(d["pressure"][k])
	c.founded_turn = int(d.get("founded_turn", 0))
	c.disorder = bool(d.get("disorder", false))
	c.auto_assign = bool(d.get("auto_assign", true))
	c.support = int(d.get("support", 60))
	c.unrest_turns = int(d.get("unrest_turns", 0))
	c.captured_turn = int(d.get("captured_turn", -100))
	return c
