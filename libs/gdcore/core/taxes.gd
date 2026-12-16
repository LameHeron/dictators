class_name Taxes
extends RefCounted
## Taxation level: how hard the treasury squeezes the people, on top of the
## science / luxury / tax split of trade. Each level (rules.taxes.levels)
## changes all gold by gold_pct and every city's content citizens and support.


static func levels(world: World) -> Array:
	return world.data.rule("taxes.levels", [])


static func level_ids(world: World) -> Array[String]:
	var out: Array[String] = []
	for l: Dictionary in levels(world):
		out.append(str(l["id"]))
	return out


static func default_id(world: World) -> String:
	return str(world.data.rule("taxes.default", "normal"))


## The player's level id (the default when unset or unknown).
static func level_id(world: World, pid: int) -> String:
	var id: String = world.player(pid).tax_level
	return id if level_ids(world).has(id) else default_id(world)


static func level(world: World, pid: int) -> Dictionary:
	var id: String = level_id(world, pid)
	for l: Dictionary in levels(world):
		if str(l["id"]) == id:
			return l
	return {}


static func set_level(world: World, pid: int, id: String) -> bool:
	if not level_ids(world).has(id):
		return false
	world.player(pid).tax_level = id
	world.changed.emit()
	return true


## Moves the level up (+1) or down (-1).
static func step(world: World, pid: int, delta: int) -> bool:
	var ids: Array[String] = level_ids(world)
	var i: int = ids.find(level_id(world, pid)) + delta
	if i < 0 or i >= ids.size():
		return false
	return set_level(world, pid, ids[i])


## Player-level effects of the level, for Modifiers.
static func effects(world: World, p: Player) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if p.barbarian:
		return out
	var l: Dictionary = level(world, p.id)
	var src: String = str(l.get("id", ""))
	if int(l.get("gold_pct", 0)) != 0:
		out.append({"kind": "yield_pct", "yield": "gold", "value": int(l["gold_pct"]), "source_type": "taxes", "source": src})
	if int(l.get("content", 0)) != 0:
		out.append({"kind": "content", "value": int(l["content"]), "source_type": "taxes", "source": src})
	if int(l.get("support", 0)) != 0:
		out.append({"kind": "support", "value": int(l["support"]), "source_type": "taxes", "source": src})
	return out
