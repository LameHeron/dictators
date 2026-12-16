class_name Religion
extends RefCounted
## Dogmas and religious units.
##
## A religion has dogma slots (rules.religion.dogma_slots, in the order they open):
## the first open_at_founding open with the religion (a founder and a follower
## belief), each later one needs following cities and faith (rules
## religion.slot_unlock), or a prophet who evangelizes. An open slot takes a free
## belief of its kind; a belief taken by one religion is gone for all others.
##   founder  - the founding player (yield_per_follower in the capital)
##   follower - every city that follows the religion
##   worship  - every city that follows the religion
##   enhancer - the founding player (effects at player level, also missionary
##              strength, spread radius and religious unit charges)
##
## Religious units are bought with faith (units faith_cost) in a city that follows
## the buyer's religion: missionaries and prophets spread it to a city they stand
## in or next to, inquisitors remove heresy in the owner's cities and halve
## foreign pressure while they stay in one, prophets can evangelize a dogma slot.

const ABILITY_SPREAD: String = "spread_religion"
const ABILITY_HERESY: String = "remove_heresy"
const ABILITY_EVANGELIZE: String = "evangelize"


static func _rule(world: World, key: String, default: Variant) -> Variant:
	return world.data.rule("religion." + key, default)


# ---------------------------------------------------------------- dogma slots

## Slot kinds in the order they open.
static func slot_kinds(world: World) -> Array:
	return _rule(world, "dogma_slots", ["founder", "follower"])


## Number of open slots of a religion.
static func open_slots(world: World, rel_id: String) -> int:
	if not world.religions.has(rel_id):
		return 0
	var rel: Dictionary = world.religions[rel_id]
	return int(rel.get("slots", int(_rule(world, "open_at_founding", 2))))


## Kind of the first open slot that has no belief yet, or "".
static func pending_kind(world: World, rel_id: String) -> String:
	if not world.religions.has(rel_id):
		return ""
	var taken: int = (world.religions[rel_id]["beliefs"] as Array).size()
	var kinds: Array = slot_kinds(world)
	if taken < open_slots(world, rel_id) and taken < kinds.size():
		return str(kinds[taken])
	return ""


## What opening the next slot needs: { followers, faith, kind }, or {} when all are open.
static func next_unlock(world: World, rel_id: String) -> Dictionary:
	var n: int = open_slots(world, rel_id)
	var kinds: Array = slot_kinds(world)
	if n >= kinds.size():
		return {}
	var idx: int = n - int(_rule(world, "open_at_founding", 2))
	var list: Array = _rule(world, "slot_unlock", [])
	var req: Dictionary = (list[clampi(idx, 0, list.size() - 1)] as Dictionary).duplicate() if not list.is_empty() else {}
	req["kind"] = str(kinds[n])
	return req


static func can_open_slot(world: World, pid: int, free: bool = false) -> bool:
	var p: Player = world.player(pid)
	if p.religion.is_empty() or not pending_kind(world, p.religion).is_empty():
		return false
	var req: Dictionary = next_unlock(world, p.religion)
	if req.is_empty():
		return false
	if free:
		return true
	return world.religion_followers(p.religion) >= int(req.get("followers", 0)) and p.faith >= int(req.get("faith", 0))


## Opens the next dogma slot of the player's religion (free: by a prophet).
static func open_slot(world: World, pid: int, free: bool = false) -> bool:
	if not can_open_slot(world, pid, free):
		return false
	var p: Player = world.player(pid)
	var req: Dictionary = next_unlock(world, p.religion)
	if not free:
		p.faith -= int(req.get("faith", 0))
	world.religions[p.religion]["slots"] = open_slots(world, p.religion) + 1
	world.message(pid, "msg_dogma_slot", ["str:belief_kind_" + str(req.get("kind", ""))])
	world.event.emit("dogma_slot", {"player": pid, "religion": p.religion, "kind": str(req["kind"])})
	world.changed.emit()
	return true


static func can_adopt(world: World, pid: int, belief_id: String) -> bool:
	var p: Player = world.player(pid)
	if p.religion.is_empty():
		return false
	var kind: String = pending_kind(world, p.religion)
	if kind.is_empty():
		return false
	return str(world.data.find("beliefs", belief_id).get("kind", "")) == kind and world.free_beliefs(kind).has(belief_id)


## Puts a free belief into the open slot of the player's religion.
static func adopt(world: World, pid: int, belief_id: String) -> bool:
	if not can_adopt(world, pid, belief_id):
		return false
	var p: Player = world.player(pid)
	(world.religions[p.religion]["beliefs"] as Array).append(belief_id)
	world.message(pid, "msg_dogma", ["beliefs:" + belief_id, "religion:" + p.religion])
	world.event.emit("dogma", {"player": pid, "religion": p.religion, "belief": belief_id})
	world.changed.emit()
	return true


## Beliefs of a religion of the given kinds.
static func beliefs_of(world: World, rel_id: String, kinds: Array) -> Array[String]:
	var out: Array[String] = []
	if not world.religions.has(rel_id):
		return out
	for b: String in world.religions[rel_id]["beliefs"]:
		if kinds.has(str(world.data.find("beliefs", b).get("kind", ""))):
			out.append(b)
	return out


## Effects of the enhancer beliefs of the religion a player founded.
static func player_effects(world: World, p: Player) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if p.religion.is_empty():
		return out
	for b: String in beliefs_of(world, p.religion, ["enhancer"]):
		for e: Dictionary in world.data.find("beliefs", b).get("effects", []):
			var d: Dictionary = e.duplicate()
			d["source_type"] = "beliefs"
			d["source"] = b
			out.append(d)
	return out


## Sum of an enhancer effect kind for the founder of a religion.
static func founder_total(world: World, rel_id: String, kind: String) -> int:
	if not world.religions.has(rel_id):
		return 0
	var founder: Player = world.player(int(world.religions[rel_id]["founder"]))
	return Modifiers.total(player_effects(world, founder), kind)


# ---------------------------------------------------------------- religious units

static func is_religious(world: World, u: Unit) -> bool:
	return world.has_ability(u, ABILITY_SPREAD) or world.has_ability(u, ABILITY_HERESY) or world.has_ability(u, ABILITY_EVANGELIZE)


## The religion a player's religious unit would carry ("" = none).
static func religion_for(world: World, pid: int, unit_id: String) -> String:
	var def: Dictionary = world.data.find("units", unit_id)
	if (def.get("abilities", []) as Array).has(ABILITY_EVANGELIZE):
		return world.player(pid).religion
	return Support.state_religion(world, pid)


## Units this player can buy with faith in a city, with their prices.
static func faith_units(world: World, cid: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var c: City = world.city(cid)
	if c == null:
		return out
	for u: Dictionary in world.data.all("units"):
		if GameData.int_of(u, "faith_cost") <= 0:
			continue
		if not world._tech_ok(world.player(c.owner), u):
			continue
		out.append({"id": str(u["id"]), "faith": faith_cost(world, str(u["id"]))})
	return out


static func faith_cost(world: World, unit_id: String) -> int:
	return GameData.int_of(world.data.find("units", unit_id), "faith_cost") * world.speed_pct() / 100


static func can_buy(world: World, cid: int, unit_id: String) -> bool:
	var c: City = world.city(cid)
	if c == null:
		return false
	var p: Player = world.player(c.owner)
	var def: Dictionary = world.data.find("units", unit_id)
	if GameData.int_of(def, "faith_cost") <= 0 or not world._tech_ok(p, def):
		return false
	var rel: String = religion_for(world, c.owner, unit_id)
	if rel.is_empty() or c.religion != rel:
		return false
	return p.faith >= faith_cost(world, unit_id)


## Buys a religious unit with faith in a city.
static func buy(world: World, cid: int, unit_id: String) -> Unit:
	if not can_buy(world, cid, unit_id):
		return null
	var c: City = world.city(cid)
	var p: Player = world.player(c.owner)
	p.faith -= faith_cost(world, unit_id)
	var u: Unit = world.create_unit(unit_id, c.owner, c.cell, c.id)
	u.religion = religion_for(world, c.owner, unit_id)
	u.charges = GameData.int_of(world.unit_def(u), "charges", 1) + Modifiers.total(player_effects(world, p), "religious_charges")
	world.event.emit("built", {"owner": c.owner, "city": c.id, "kind": "unit", "id": unit_id})
	world.changed.emit()
	return u


## The city a religious unit acts on: the one it stands in, else a neighbor.
static func target_city(world: World, u: Unit, own: bool = false) -> City:
	var here: City = world.city_at(u.cell)
	if here != null and (not own or here.owner == u.owner):
		return here
	if not bool(_rule(world, "spread_adjacent", true)):
		return null
	for n: Vector2i in world.map.neighbors(u.cell):
		var c: City = world.city_at(world.map.wrap_cell(n))
		if c != null and (not own or c.owner == u.owner):
			return c
	return null


static func _ready(u: Unit) -> bool:
	return u != null and u.moves_left > 0 and u.charges != 0 and u.transport < 0


static func can_spread(world: World, u: Unit) -> bool:
	if not _ready(u) or not world.has_ability(u, ABILITY_SPREAD) or not world.religions.has(u.religion):
		return false
	var c: City = target_city(world, u)
	return c != null and c.religion != u.religion and not world.player(u.owner).is_at_war(c.owner)


## Pressure one spread of this unit adds.
static func strength(world: World, u: Unit) -> int:
	var base: int = GameData.int_of(world.unit_def(u), "religious_strength", 10)
	return base * (100 + founder_total(world, u.religion, "missionary_strength_pct")) / 100


## Spreads the unit's religion to the city it stands in or next to.
static func spread(world: World, uid: int) -> bool:
	var u: Unit = world.unit(uid)
	if not can_spread(world, u):
		return false
	var c: City = target_city(world, u)
	var add: int = strength(world, u) * shield_pct(world, c, u.religion) / 100
	c.pressure[u.religion] = int(c.pressure.get(u.religion, 0)) + add
	world.check_conversion(c)
	world.event.emit("spread", {"unit": uid, "owner": u.owner, "city": c.id, "religion": u.religion})
	_use(world, u)
	return true


static func can_remove_heresy(world: World, u: Unit) -> bool:
	if not _ready(u) or not world.has_ability(u, ABILITY_HERESY) or not world.religions.has(u.religion):
		return false
	var c: City = target_city(world, u, true)
	if c == null:
		return false
	if c.religion != u.religion:
		return true
	for rid: String in c.pressure:
		if rid != u.religion and int(c.pressure[rid]) > 0:
			return true
	return false


## Wipes foreign pressure in an own city and brings it back to the unit's religion.
static func remove_heresy(world: World, uid: int) -> bool:
	var u: Unit = world.unit(uid)
	if not can_remove_heresy(world, u):
		return false
	var c: City = target_city(world, u, true)
	var keep: int = maxi(int(c.pressure.get(u.religion, 0)), world.data.rule_int("religion.convert_threshold", 20))
	c.pressure.clear()
	c.pressure[u.religion] = keep
	if c.religion != u.religion:
		c.religion = u.religion
		world.message(c.owner, "msg_converted", [c.name, "religion:" + u.religion])
		world.event.emit("converted", {"city": c.id, "religion": u.religion})
	world.event.emit("heresy_removed", {"unit": uid, "owner": u.owner, "city": c.id})
	_use(world, u)
	return true


static func can_evangelize(world: World, u: Unit) -> bool:
	if not _ready(u) or not world.has_ability(u, ABILITY_EVANGELIZE):
		return false
	var p: Player = world.player(u.owner)
	return not p.religion.is_empty() and u.religion == p.religion and can_open_slot(world, u.owner, true)


## A prophet opens the next dogma slot of its founder's religion and is spent.
static func evangelize(world: World, uid: int) -> bool:
	var u: Unit = world.unit(uid)
	if not can_evangelize(world, u):
		return false
	open_slot(world, u.owner, true)
	world.remove_unit(uid)
	world.changed.emit()
	return true


static func _use(world: World, u: Unit) -> void:
	u.charges -= 1
	u.moves_left = 0
	u.done = true
	if u.charges <= 0:
		world.remove_unit(u.id)
	world.changed.emit()


## Percent of foreign pressure that reaches a city (an inquisitor of the owner
## guarding the city's own religion holds the rest back).
static func shield_pct(world: World, c: City, rel_id: String) -> int:
	if c == null or c.religion.is_empty() or rel_id == c.religion:
		return 100
	for u: Unit in world.units_at(c.cell):
		if u.owner == c.owner and u.religion == c.religion and world.has_ability(u, ABILITY_HERESY):
			return int(_rule(world, "inquisitor_shield_pct", 50))
	return 100


# ---------------------------------------------------------------- AI

## Opens dogma slots, picks dogmas and buys religious units.
static func ai_turn(world: World, pid: int) -> void:
	var p: Player = world.player(pid)
	if not p.religion.is_empty():
		var kind: String = pending_kind(world, p.religion)
		if kind.is_empty() and can_open_slot(world, pid):
			open_slot(world, pid)
			kind = pending_kind(world, p.religion)
		if not kind.is_empty():
			var free: Array[String] = world.free_beliefs(kind)
			if not free.is_empty():
				adopt(world, pid, free[world.rng.randi_range(0, free.size() - 1)])
	var rel: String = Support.state_religion(world, pid)
	if rel.is_empty():
		return
	var have := 0
	for u: Unit in world.units_of(pid):
		if is_religious(world, u):
			have += 1
	if have >= int(_rule(world, "ai_missionaries", 2)):
		return
	var reserve: int = int(_rule(world, "ai_faith_reserve", 40))
	var want: String = ""
	# An inquisitor when one of our cities fell to another faith, else a missionary.
	for c: City in world.cities_of(pid):
		if not c.religion.is_empty() and c.religion != rel:
			want = "inquisitor"
			break
	for c2: City in world.cities_of(pid):
		for uid: String in ([want] if not want.is_empty() else ["missionary"]):
			if world.data.has_item("units", uid) and can_buy(world, c2.id, uid) and p.faith - faith_cost(world, uid) >= reserve:
				buy(world, c2.id, uid)
				return


## Moves an AI religious unit. Returns false when it is not one.
static func ai_move(world: World, p: Player, u: Unit) -> bool:
	if not is_religious(world, u):
		return false
	if can_evangelize(world, u) and pending_kind(world, p.religion).is_empty():
		evangelize(world, u.id)
		return true
	if can_remove_heresy(world, u):
		remove_heresy(world, u.id)
		return true
	if can_spread(world, u):
		spread(world, u.id)
		return true
	# Walk next to the nearest city that does not follow our religion yet.
	var best: City = null
	var best_d := 999
	var heresy: bool = world.has_ability(u, ABILITY_HERESY)
	for c: City in world.cities.values():
		if c.religion == u.religion or (heresy and c.owner != u.owner) or (not heresy and p.is_at_war(c.owner)):
			continue
		if not heresy and c.owner != u.owner and not p.met.has(c.owner):
			continue
		var d: int = world.map.distance(u.cell, c.cell)
		if d < best_d:
			best_d = d
			best = c
	if best == null:
		world.fortify(u.id)
		return true
	var goal: Vector2i = best.cell
	if best.owner != u.owner:
		for n: Vector2i in world.map.neighbors(best.cell):
			var wn: Vector2i = world.map.wrap_cell(n)
			if world.is_land(wn) and world.city_at(wn) == null and not world.has_enemy_unit(wn, u.owner):
				goal = wn
				break
	if not world.set_goto(u.id, goal):
		world.fortify(u.id)
		return true
	var u2: Unit = world.unit(u.id)
	if u2 != null and u2.moves_left > 0:
		if can_spread(world, u2):
			spread(world, u2.id)
		elif can_remove_heresy(world, u2):
			remove_heresy(world, u2.id)
	return true
