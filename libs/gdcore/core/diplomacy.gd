class_name Diplomacy
extends RefCounted
## Relations, treaties and deals between civilizations (rules.diplomacy).
##
## Attitude of A toward B is a sum of reasons (shared border, wars, trade,
## religion, government, gifts, treaties, strength). Treaties live in
## world.treaties: open borders and resource deals run for some turns, alliances
## until war. A deal trades items both ways: gold, techs, resources, cities, open
## borders, an alliance or peace. The AI values each item and accepts a deal
## worth it to it, adjusted by its attitude; it also proposes deals itself.

const KINDS: Array[String] = ["gold", "tech", "resource", "city", "open_borders", "alliance", "peace"]


static func _r(world: World, key: String, default: Variant) -> Variant:
	return world.data.rule("diplomacy." + key, default)


# ---------------------------------------------------------------- treaties

static func has_treaty(world: World, a: int, b: int, kind: String) -> bool:
	for t: Dictionary in world.treaties:
		if str(t["kind"]) != kind:
			continue
		if (int(t["a"]) == a and int(t["b"]) == b) or (int(t["a"]) == b and int(t["b"]) == a):
			return true
	return false


static func allies_of(world: World, pid: int) -> Array[int]:
	var out: Array[int] = []
	for t: Dictionary in world.treaties:
		if str(t["kind"]) == "alliance":
			if int(t["a"]) == pid:
				out.append(int(t["b"]))
			elif int(t["b"]) == pid:
				out.append(int(t["a"]))
	return out


static func open_borders(world: World, a: int, b: int) -> bool:
	return has_treaty(world, a, b, "open_borders") or has_treaty(world, a, b, "alliance")


## Whether a unit of pid may enter land owned by other in peace.
static func may_enter(world: World, pid: int, other: int) -> bool:
	if other < 0 or other == pid:
		return true
	var p: Player = world.player(pid)
	var o: Player = world.player(other)
	if p == null or o == null or o.barbarian or p.barbarian or p.is_at_war(other):
		return true
	return open_borders(world, pid, other)


static func _remove(world: World, a: int, b: int, kinds: Array) -> void:
	for i: int in range(world.treaties.size() - 1, -1, -1):
		var t: Dictionary = world.treaties[i]
		if not kinds.has(str(t["kind"])):
			continue
		if (int(t["a"]) == a and int(t["b"]) == b) or (int(t["a"]) == b and int(t["b"]) == a):
			world.treaties.remove_at(i)


## War cancels treaties between the two and calls the victim's allies in.
static func on_war(world: World, aggressor: int, victim: int) -> void:
	world._dip_cache.clear()
	_remove(world, aggressor, victim, ["open_borders", "alliance", "resource"])
	Pipelines.on_war(world, aggressor, victim)
	remember(world, victim, aggressor, "declared_war", -int(_r(world, "war_memory", 30)), int(_r(world, "memory_turns", 50)))
	for ally: int in allies_of(world, victim):
		if ally != aggressor and world.player(ally).alive and not world.player(ally).is_at_war(aggressor):
			world.meet(ally, aggressor)
			world.declare_war(ally, aggressor)
			world.message(ally, "msg_ally_war", [world.civ_key(victim), world.civ_key(aggressor)])


## Drops treaties whose time ran out.
static func update(world: World) -> void:
	world._dip_cache.clear()
	for i: int in range(world.treaties.size() - 1, -1, -1):
		var t: Dictionary = world.treaties[i]
		var until: int = int(t.get("until", -1))
		if until >= 0 and world.turn >= until:
			world.treaties.remove_at(i)
			world.message(int(t["a"]), "msg_treaty_ended", [world.civ_key(int(t["b"])), "str:dip_item_" + str(t["kind"])])
			world.message(int(t["b"]), "msg_treaty_ended", [world.civ_key(int(t["a"])), "str:dip_item_" + str(t["kind"])])
	for k: String in world.memory.keys():
		var list: Array = world.memory[k]
		for j: int in range(list.size() - 1, -1, -1):
			if int(list[j]["until"]) <= world.turn:
				list.remove_at(j)
		if list.is_empty():
			world.memory.erase(k)


## Resources the player gets by deals.
static func resource_imports(world: World, pid: int) -> Dictionary:
	var out: Dictionary = {}
	for t: Dictionary in world.treaties:
		if str(t["kind"]) == "resource" and int(t["b"]) == pid:
			out[str(t["id"])] = true
	return out


# ---------------------------------------------------------------- attitude

## Something a civilization remembers about another for a while.
static func remember(world: World, who: int, about: int, reason: String, value: int, turns: int) -> void:
	world._dip_cache.clear()
	var k: String = "%d:%d" % [who, about]
	var list: Array = world.memory.get(k, [])
	list.append({"reason": reason, "value": value, "until": world.turn + turns})
	world.memory[k] = list


## Attitude of a toward b: [total, [[reason key, value], ...]] (cached for the turn).
static func attitude(world: World, a: int, b: int) -> Array:
	var key: String = "%d:%d:%d:%d:%d" % [world.turn, a, b, world.treaties.size(), world.memory.size()]
	if world._dip_cache.has(key):
		return world._dip_cache[key]
	if world._dip_cache.size() > 400:
		world._dip_cache.clear()
	var res: Array = _attitude(world, a, b)
	world._dip_cache[key] = res
	return res


static func _attitude(world: World, a: int, b: int) -> Array:
	var parts: Array = []
	var pa: Player = world.player(a)
	var pb: Player = world.player(b)
	if pa == null or pb == null:
		return [0, parts]
	if pa.is_at_war(b):
		parts.append(["dip_r_war", int(_r(world, "war_attitude", -40))])
	# Borders: land of a touching land of b.
	var touching := 0
	for i: int in world.tile_owner.size():
		if world.tile_owner[i] != a:
			continue
		for n: Vector2i in world.map.neighbors(world.map.cell_of(i)):
			var w: Vector2i = world.map.wrap_cell(n)
			if world.map.in_bounds(w) and world.owner_at(w) == b:
				touching += 1
				break
	if touching > 0:
		parts.append(["dip_r_border", -mini(int(_r(world, "border_max", 15)), 2 + touching / 3)])
	var routes := 0
	for r: Dictionary in world.trade_routes:
		var ca: City = world.city(int(r["from"]))
		var cb: City = world.city(int(r["to"]))
		if ca != null and cb != null and ((ca.owner == a and cb.owner == b) or (ca.owner == b and cb.owner == a)):
			routes += 1
	if routes > 0:
		parts.append(["dip_r_trade", mini(15, routes * 5)])
	var ra: String = _state_religion(world, a)
	var rb: String = _state_religion(world, b)
	if not ra.is_empty() and not rb.is_empty():
		parts.append(["dip_r_same_religion", 10] if ra == rb else ["dip_r_other_religion", -5])
	parts.append(["dip_r_same_government", 8] if pa.government == pb.government else ["dip_r_other_government", -3])
	if has_treaty(world, a, b, "alliance"):
		parts.append(["dip_r_alliance", 20])
	elif has_treaty(world, a, b, "open_borders"):
		parts.append(["dip_r_open_borders", 5])
	var supply: int = Pipelines.attitude_part(world, a, b)
	if supply > 0:
		parts.append(["dip_r_supply", supply])
	var sa: int = world.military_strength(a)
	var sb: int = world.military_strength(b)
	if sb > sa * 2:
		parts.append(["dip_r_fear", 8])
	elif sa > sb * 2:
		parts.append(["dip_r_contempt", -5])
	var sums: Dictionary = {}
	for m: Dictionary in world.memory.get("%d:%d" % [a, b], []):
		sums[m["reason"]] = int(sums.get(m["reason"], 0)) + int(m["value"])
	for reason: String in sums:
		parts.append(["dip_r_" + reason, clampi(int(sums[reason]), -60, 40)])
	var total := 0
	for p2: Array in parts:
		total += int(p2[1])
	return [clampi(total, -100, 100), parts]


static func attitude_value(world: World, a: int, b: int) -> int:
	return int(attitude(world, a, b)[0])


## The religion most of a player's cities follow, or "".
static func _state_religion(world: World, pid: int) -> String:
	var count: Dictionary = {}
	for c: City in world.cities_of(pid):
		if not c.religion.is_empty():
			count[c.religion] = int(count.get(c.religion, 0)) + 1
	var best := ""
	var best_n := 0
	for r: String in count:
		if int(count[r]) > best_n:
			best_n = int(count[r])
			best = r
	return best


static func attitude_word(value: int) -> String:
	if value >= 40:
		return "dip_att_friendly"
	if value >= 10:
		return "dip_att_cordial"
	if value > -10:
		return "dip_att_neutral"
	if value > -40:
		return "dip_att_wary"
	return "dip_att_hostile"


# ---------------------------------------------------------------- deals

## Items one side can put on the table toward another.
static func offerable(world: World, giver: int, taker: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var g: Player = world.player(giver)
	var t: Player = world.player(taker)
	var war: bool = g.is_at_war(taker)
	if war:
		out.append({"kind": "peace"})
	if g.gold > 0:
		for amount: int in [25, 50, 100, 200, 400]:
			if g.gold >= amount:
				out.append({"kind": "gold", "amount": amount})
	if not war:
		for tid: String in g.techs:
			if not t.techs.has(tid) and world.can_research(taker, tid):
				out.append({"kind": "tech", "id": tid})
		var own: Dictionary = Trade.own_resources(world, giver)
		var theirs: Dictionary = Trade.resources(world, taker)
		for rid: String in own:
			var kind: String = str(world.data.find("resources", rid).get("kind", "bonus"))
			if kind != "bonus" and not theirs.has(rid):
				out.append({"kind": "resource", "id": rid})
		if not open_borders(world, giver, taker):
			out.append({"kind": "open_borders"})
		if not has_treaty(world, giver, taker, "alliance"):
			out.append({"kind": "alliance"})
	for c: City in world.cities_of(giver):
		if not c.has_building(world.palace_id()):
			out.append({"kind": "city", "id": c.id})
	return out


## What an item is worth to `who`, in gold, when `who` receives it from `other`.
static func value_get(world: World, who: int, other: int, item: Dictionary) -> int:
	match str(item["kind"]):
		"gold":
			return int(item["amount"])
		"tech":
			return world.tech_cost(str(item["id"])) * int(_r(world, "tech_value_pct", 80)) / 100
		"resource":
			var rd: Dictionary = world.data.find("resources", str(item["id"]))
			var kind: String = str(rd.get("kind", "bonus"))
			if Trade.resources(world, who).has(str(item["id"])):
				return 5
			if kind == "luxury":
				return int(_r(world, "luxury_value", 60))
			if kind == "manufactured":
				return int(_r(world, "manufactured_value", 140))
			return int(_r(world, "strategic_value", 90))
		"city":
			var c: City = world.city(int(item["id"]))
			return 0 if c == null else 80 + c.size * 40 + c.buildings.size() * 25
		"open_borders":
			return 10
		"alliance":
			return 40 if attitude_value(world, who, other) >= int(_r(world, "alliance_attitude", 35)) else -400
		"peace":
			return _peace_value(world, who, other)
	return 0


## What giving an item costs `who`.
static func value_give(world: World, who: int, other: int, item: Dictionary) -> int:
	match str(item["kind"]):
		"gold":
			return int(item["amount"])
		"tech":
			return world.tech_cost(str(item["id"])) * int(_r(world, "tech_cost_pct", 50)) / 100
		"resource":
			var n: int = int(Trade.own_resources(world, who).get(str(item["id"]), 0))
			return 10 if n >= 2 else 40
		"city":
			var c: City = world.city(int(item["id"]))
			return 0 if c == null else (200 + c.size * 80 + c.buildings.size() * 40)
		"open_borders":
			return 10 if attitude_value(world, who, other) >= 0 else 200
		"alliance":
			return 0
		"peace":
			return 0
	return 0


## Peace is worth more the worse the war goes and the longer it lasts.
static func _peace_value(world: World, who: int, other: int) -> int:
	var mine: int = world.military_strength(who)
	var theirs: int = maxi(1, world.military_strength(other))
	var turns: int = world.turn - int(world.player(who).at_war.get(other, world.turn))
	return int(float(theirs - mine) / float(theirs) * 300.0) + turns * 5 - 40


## The deal's worth to `who` (who receives `get` and gives `give`), with attitude.
static func deal_balance(world: World, who: int, other: int, get: Array, give: Array) -> int:
	var v := 0
	for it: Dictionary in get:
		v += value_get(world, who, other, it)
	for it2: Dictionary in give:
		v -= value_give(world, who, other, it2)
	return v + attitude_value(world, who, other) * int(_r(world, "attitude_weight", 2))


## Whether an AI accepts: the deal must be worth it and relations not too bad.
static func accepts(world: World, who: int, other: int, get: Array, give: Array) -> bool:
	if get.is_empty() and give.is_empty():
		return false
	for it: Dictionary in get + give:
		if str(it["kind"]) == "alliance" and attitude_value(world, who, other) < int(_r(world, "alliance_attitude", 35)):
			return false
	if attitude_value(world, who, other) <= int(_r(world, "refuse_below", -50)):
		return false
	return deal_balance(world, who, other, get, give) >= 0


## Carries out a deal: a gives `give_a` to b, b gives `give_b` to a.
static func execute(world: World, a: int, b: int, give_a: Array, give_b: Array) -> void:
	for it: Dictionary in give_a:
		_transfer(world, a, b, it)
	for it2: Dictionary in give_b:
		_transfer(world, b, a, it2)
	remember(world, a, b, "deal", int(_r(world, "deal_memory", 5)), int(_r(world, "memory_turns", 50)))
	remember(world, b, a, "deal", int(_r(world, "deal_memory", 5)), int(_r(world, "memory_turns", 50)))
	world.message(a, "msg_deal_done", [world.civ_key(b)])
	world.message(b, "msg_deal_done", [world.civ_key(a)])
	world.event.emit("deal", {"a": a, "b": b})
	world.changed.emit()


static func _transfer(world: World, from: int, to: int, it: Dictionary) -> void:
	var turns: int = int(_r(world, "treaty_turns", 30))
	match str(it["kind"]):
		"gold":
			var g: int = mini(int(it["amount"]), world.player(from).gold)
			world.player(from).gold -= g
			world.player(to).gold += g
			if g >= 50:
				remember(world, to, from, "gift", mini(20, g / 20), 30)
		"tech":
			world.player(to).techs[str(it["id"])] = true
			world.update_era(world.player(to))
		"resource":
			world.treaties.append({"kind": "resource", "a": from, "b": to, "id": str(it["id"]), "until": world.turn + turns})
		"city":
			var c: City = world.city(int(it["id"]))
			if c != null and c.owner == from:
				world.transfer_city(c, to)
		"open_borders":
			if not has_treaty(world, from, to, "open_borders"):
				world.treaties.append({"kind": "open_borders", "a": from, "b": to, "until": world.turn + turns})
		"alliance":
			if not has_treaty(world, from, to, "alliance"):
				world.treaties.append({"kind": "alliance", "a": from, "b": to, "until": -1})
		"peace":
			world.make_peace(from, to)


## A deal waiting for a human: { from, to, give, get } where `give` goes from
## `from` to `to` and `get` from `to` to `from`.
static func offer_to_human(world: World, from: int, to: int, give: Array, get: Array) -> void:
	if offers_muted(world, from, to):
		return
	for o: Dictionary in world.deal_offers:
		if int(o["from"]) == from and int(o["to"]) == to:
			return
	world.deal_offers.append({"from": from, "to": to, "give": give, "get": get})
	world.event.emit("deal_offer", {"from": from, "to": to})


## Answers a deal offer. `snooze` declines it and also refuses any further
## offers from the same civilization for rules.diplomacy.snooze_turns turns.
static func answer_offer(world: World, index: int, accept: bool, snooze: bool = false) -> void:
	if index < 0 or index >= world.deal_offers.size():
		return
	var o: Dictionary = world.deal_offers[index]
	world.deal_offers.remove_at(index)
	if accept:
		execute(world, int(o["from"]), int(o["to"]), o["give"], o["get"])
		return
	remember(world, int(o["from"]), int(o["to"]), "refused", -3, 20)
	if snooze:
		mute_offers(world, int(o["from"]), int(o["to"]), snooze_turns(world))


## How many turns "No for N turns" keeps a civilization's offers away.
static func snooze_turns(world: World) -> int:
	return int(_r(world, "snooze_turns", 10))


## `to` refuses deal offers from `from` until turn + turns.
static func mute_offers(world: World, from: int, to: int, turns: int) -> void:
	world.deal_mutes["%d:%d" % [from, to]] = world.turn + turns
	# Offers from the same civilization that are already waiting go too.
	for i: int in range(world.deal_offers.size() - 1, -1, -1):
		if int(world.deal_offers[i]["from"]) == from and int(world.deal_offers[i]["to"]) == to:
			world.deal_offers.remove_at(i)


## Whether `to` does not want to hear deal offers from `from` right now.
static func offers_muted(world: World, from: int, to: int) -> bool:
	var key: String = "%d:%d" % [from, to]
	if not world.deal_mutes.has(key):
		return false
	if world.turn >= int(world.deal_mutes[key]):
		world.deal_mutes.erase(key)
		return false
	return true


## A human (or any player) proposes a deal to an AI: true when it was accepted.
static func propose(world: World, from: int, to: int, give: Array, get: Array) -> bool:
	if world.player(to).human:
		offer_to_human(world, from, to, give, get)
		return false
	if accepts(world, to, from, give, get):
		execute(world, from, to, give, get)
		return true
	return false


# ---------------------------------------------------------------- AI

## An AI looks for useful deals with the civilizations it knows.
static func ai_turn(world: World, pid: int) -> void:
	var p: Player = world.player(pid)
	if p.human or p.barbarian:
		return
	var chance: int = int(_r(world, "ai_deal_pct", 25))
	for other: int in p.met.keys():
		var o: Player = world.player(other)
		if o == null or not o.alive or o.barbarian:
			continue
		if world.rng.randi_range(1, 100) > chance:
			continue
		var deal: Array = _ai_idea(world, pid, other)
		if deal.is_empty():
			continue
		var give: Array = deal[0]
		var get: Array = deal[1]
		if o.human:
			if deal_balance(world, pid, other, get, give) >= 0:
				offer_to_human(world, pid, other, give, get)
		elif accepts(world, other, pid, give, get) and deal_balance(world, pid, other, get, give) >= 0:
			execute(world, pid, other, give, get)


## One idea for a deal with `other`: [what pid gives, what pid gets] or [].
static func _ai_idea(world: World, pid: int, other: int) -> Array:
	var p: Player = world.player(pid)
	var att: int = attitude_value(world, pid, other)
	if p.is_at_war(other):
		if _peace_value(world, pid, other) > 0:
			var give: Array = []
			if world.military_strength(pid) * 2 < world.military_strength(other) and p.gold >= 50:
				give.append({"kind": "gold", "amount": mini(200, p.gold / 2 / 25 * 25)})
			return [give, [{"kind": "peace"}]]
		return []
	var mine: Array[Dictionary] = offerable(world, pid, other)
	var theirs: Array[Dictionary] = offerable(world, other, pid)
	# Resources and techs we lack, paid with something of ours they lack.
	var wants: Array[Dictionary] = []
	for it: Dictionary in theirs:
		if str(it["kind"]) in ["resource", "tech"]:
			wants.append(it)
	if att >= int(_r(world, "alliance_attitude", 35)) and not has_treaty(world, pid, other, "alliance"):
		return [[{"kind": "alliance"}], [{"kind": "alliance"}]]
	if att >= 10 and not open_borders(world, pid, other):
		return [[{"kind": "open_borders"}], [{"kind": "open_borders"}]]
	if wants.is_empty():
		return []
	var want: Dictionary = wants[world.rng.randi_range(0, wants.size() - 1)]
	var need: int = value_give(world, other, pid, want)
	for it2: Dictionary in mine:
		if str(it2["kind"]) in ["resource", "tech"] and value_get(world, other, pid, it2) >= need:
			return [[it2], [want]]
	for it3: Dictionary in mine:
		if str(it3["kind"]) == "gold" and int(it3["amount"]) >= need and int(it3["amount"]) <= value_get(world, pid, other, want):
			return [[it3], [want]]
	return []
