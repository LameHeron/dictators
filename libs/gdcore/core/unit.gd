class_name Unit
extends RefCounted
## A unit on the map. Move points are counted in twelfths (MP) so roads can cost
## 1/3, 1/4, 1/6 or 1/12 of a move point.

## Fractions of a move point that moves_left counts in.
const MP: int = 12

var id: int = 0
var type: String = ""
var owner: int = -1
var cell: Vector2i = Vector2i.ZERO
var moves_left: int = 0          # twelfths of a move point (MP)
var veteran: bool = false
var fortified: bool = false
var activity: String = ""        # "", "fortify", "sentry", "build", "explore", "auto_survey", "goto", "auto"
var build_target: String = ""    # improvement id while activity == "build"
var build_progress: int = 0
var home_city: int = -1
var transport: int = -1          # id of the ship carrying this unit
var goto_path: Array[Vector2i] = []
var done: bool = false           # skipped by the player this turn
var title: String = ""
var fuel: int = -1               # air units: turns they may still stay away from a base
var charges: int = -1            # religious units: uses left (-1 = none)
var religion: String = ""        # religious units: the religion they carry


func to_dict() -> Dictionary:
	var path: Array = []
	for c: Vector2i in goto_path:
		path.append([c.x, c.y])
	return {
		"id": id, "type": type, "owner": owner, "x": cell.x, "y": cell.y,
		"moves_left": moves_left, "mp": MP, "veteran": veteran, "fortified": fortified,
		"activity": activity, "build_target": build_target, "build_progress": build_progress,
		"home_city": home_city, "transport": transport, "goto": path, "done": done, "title": title, "fuel": fuel,
		"charges": charges, "religion": religion,
	}


static func from_dict(d: Dictionary) -> Unit:
	var u := Unit.new()
	u.id = int(d["id"])
	u.type = str(d["type"])
	u.owner = int(d["owner"])
	u.cell = Vector2i(int(d["x"]), int(d["y"]))
	# Saves before twelfths counted thirds.
	u.moves_left = int(d.get("moves_left", 0)) * MP / maxi(1, int(d.get("mp", 3)))
	u.veteran = bool(d.get("veteran", false))
	u.fortified = bool(d.get("fortified", false))
	u.activity = str(d.get("activity", ""))
	u.build_target = str(d.get("build_target", ""))
	u.build_progress = int(d.get("build_progress", 0))
	u.home_city = int(d.get("home_city", -1))
	u.transport = int(d.get("transport", -1))
	for p: Array in d.get("goto", []):
		u.goto_path.append(Vector2i(int(p[0]), int(p[1])))
	u.done = bool(d.get("done", false))
	u.title = str(d.get("title", ""))
	u.fuel = int(d.get("fuel", -1))
	u.charges = int(d.get("charges", -1))
	u.religion = str(d.get("religion", ""))
	return u
