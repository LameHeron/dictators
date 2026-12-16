class_name Policies
extends RefCounted
## Government policy slots filled with civic cards.
##
## Every civic unlocks a policy card (civics card: { slot, name, effects }). A
## government has slots by kind (governments policy_slots); civics with a
## policy_slot effect add more. A card goes into a slot of its own kind or into
## a wildcard slot, and only into one slot at a time. Its effects apply at player
## level while it sits in a slot of the current government.
##
## Changing cards is free right after a civic is adopted or the government
## changes (Player.policy_free, until the end of that player's next turn);
## otherwise each card put in costs gold (rules.policies).
##
## Slot keys are "<kind>:<n>", e.g. "economic:0".

const WILDCARD: String = "wildcard"


static func kinds(world: World) -> Array:
	return world.data.rule("policies.kinds", ["military", "economic", "diplomatic", WILDCARD])


## Slots by kind: the government's plus those civics add.
static func slots(world: World, pid: int) -> Dictionary:
	var p: Player = world.player(pid)
	var out: Dictionary = {}
	var gov: Dictionary = world.data.find("governments", p.government)
	for k: String in (gov.get("policy_slots", {}) as Dictionary):
		out[k] = int(gov["policy_slots"][k])
	if (gov.get("policy_slots", {}) as Dictionary).is_empty():
		return out   # anarchy: no slots at all
	for cid: String in p.civics:
		for e: Dictionary in world.data.find("civics", cid).get("effects", []):
			if str(e.get("kind", "")) == "policy_slot":
				var k2: String = str(e.get("slot", WILDCARD))
				out[k2] = int(out.get(k2, 0)) + int(e.get("value", 1))
	return out


## Slot keys in display order.
static func slot_keys(world: World, pid: int) -> Array[String]:
	var s: Dictionary = slots(world, pid)
	var out: Array[String] = []
	for k: String in kinds(world):
		for i: int in int(s.get(k, 0)):
			out.append("%s:%d" % [k, i])
	return out


static func slot_kind(key: String) -> String:
	return key.get_slice(":", 0)


static func card(world: World, civic_id: String) -> Dictionary:
	return world.data.find("civics", civic_id).get("card", {})


## Civics whose cards the player has unlocked, in data order.
static func unlocked(world: World, pid: int) -> Array[String]:
	var p: Player = world.player(pid)
	var out: Array[String] = []
	for c: Dictionary in world.data.all("civics"):
		if p.civics.has(str(c["id"])) and c.has("card"):
			out.append(str(c["id"]))
	return out


static func fits(world: World, key: String, civic_id: String) -> bool:
	var kind: String = slot_kind(key)
	var c: Dictionary = card(world, civic_id)
	return not c.is_empty() and (kind == WILDCARD or str(c.get("slot", "")) == kind)


## Cards a slot can take.
static func cards_for(world: World, pid: int, key: String) -> Array[String]:
	var out: Array[String] = []
	for cid: String in unlocked(world, pid):
		if fits(world, key, cid):
			out.append(cid)
	return out


## Cards in effect: in slots the current government has.
static func active(world: World, pid: int) -> Array[String]:
	var p: Player = world.player(pid)
	var out: Array[String] = []
	for key: String in slot_keys(world, pid):
		var cid: String = str(p.policies.get(key, ""))
		if not cid.is_empty() and p.civics.has(cid) and fits(world, key, cid):
			out.append(cid)
	return out


## Gold to put one card into a slot now (0 while changes are free).
static func swap_cost(world: World, pid: int) -> int:
	var p: Player = world.player(pid)
	if p.policy_free:
		return 0
	return world.data.rule_int("policies.swap_gold", 30) + world.data.rule_int("policies.swap_gold_per_era", 15) * maxi(0, world.era_index(p.era))


static func can_set(world: World, pid: int, key: String, civic_id: String) -> bool:
	var p: Player = world.player(pid)
	if not slot_keys(world, pid).has(key):
		return false
	if civic_id.is_empty():
		return true
	if not p.civics.has(civic_id) or not fits(world, key, civic_id) or str(p.policies.get(key, "")) == civic_id:
		return false
	return p.gold >= swap_cost(world, pid)


## Puts a card into a slot ("" empties it). A card already in another slot moves.
static func set_card(world: World, pid: int, key: String, civic_id: String) -> bool:
	if not can_set(world, pid, key, civic_id):
		return false
	var p: Player = world.player(pid)
	if civic_id.is_empty():
		p.policies.erase(key)
	else:
		p.gold -= swap_cost(world, pid)
		for k: String in p.policies.keys():
			if str(p.policies[k]) == civic_id:
				p.policies.erase(k)
		p.policies[key] = civic_id
	world.event.emit("policy", {"player": pid, "slot": key, "civic": civic_id})
	world.changed.emit()
	return true


## Drops cards from slots the government no longer has (after a revolution).
static func prune(world: World, pid: int) -> void:
	var p: Player = world.player(pid)
	var keys: Array[String] = slot_keys(world, pid)
	for k: String in p.policies.keys():
		if not keys.has(k) or not fits(world, k, str(p.policies[k])):
			p.policies.erase(k)


## Effects of the active cards, tagged with their civic.
static func effects(world: World, p: Player) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if p.policies.is_empty():
		return out
	for cid: String in active(world, p.id):
		for e: Dictionary in card(world, cid).get("effects", []):
			var d: Dictionary = e.duplicate()
			d["source_type"] = "policies"
			d["source"] = cid
			out.append(d)
	return out


## Card name in a language.
static func card_name(world: World, civic_id: String, lang: String) -> String:
	return GameData.text_of(card(world, civic_id), "name", lang)


# ---------------------------------------------------------------- AI

## Rough worth of a card for an AI: later civics first, war cards in war.
static func _score(world: World, pid: int, civic_id: String) -> int:
	var c: Dictionary = card(world, civic_id)
	var s: int = world.data.index_of("civics", civic_id)
	if str(c.get("slot", "")) == "military" and world.in_war(pid):
		s += 50
	return s


## Fills empty slots (and re-sorts them while changes are free).
static func ai_fill(world: World, pid: int) -> void:
	var p: Player = world.player(pid)
	var keys: Array[String] = slot_keys(world, pid)
	if keys.is_empty():
		return
	var empty := false
	for k: String in keys:
		if not p.policies.has(k):
			empty = true
	if not p.policy_free and not empty:
		return
	if p.policy_free:
		p.policies.clear()
	var cards: Array[String] = unlocked(world, pid)
	cards.sort_custom(func(a: String, b: String) -> bool: return _score(world, pid, a) > _score(world, pid, b))
	var used: Dictionary = {}
	for k: String in p.policies:
		used[str(p.policies[k])] = true
	# Own-kind slots first, wildcards take the best leftovers.
	for pass_: int in 2:
		for k: String in keys:
			if p.policies.has(k) or (pass_ == 0) == (slot_kind(k) == WILDCARD):
				continue
			for cid: String in cards:
				if not used.has(cid) and fits(world, k, cid) and p.gold >= swap_cost(world, pid):
					p.gold -= swap_cost(world, pid)
					p.policies[k] = cid
					used[cid] = true
					break
