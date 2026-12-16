class_name Pipelines
extends RefCounted
## Oil and gas pipelines, sea terminals and supply contracts (rules.pipelines).
##
## Pipes are tile improvements on the layers pipeline_oil and pipeline_gas, so an
## oil pipe and a gas pipe may share a tile with a road and a farm. Connected
## pipes of one kind form a network. A city joins every network of that kind
## that touches its center or one of its districts, and a city with a sea
## terminal of the kind (oil terminal, LNG terminal) is linked by tankers to
## every other terminal city of the kind. Everything joined that way is one
## group.
##
## A deposit of oil or gas with a pipe of its kind on it is a source: it gives
## the tile's owner `units_per_source` units a turn (when the owner can extract
## it). In every group the owner's units go first to its supply contracts with
## buyers who have a city in the group, then to its own cities there. A unit of
## oil gives the receiving city production, a unit of gas energy; a contract
## also gives the buyer access to the resource.
##
## Contracts live in world.supply_deals:
##   { id, res, seller, buyer, units, price, since, state: active|cut, cut_by, delivered }
## The buyer pays `price` gold per delivered unit every turn. The price changes
## only when both sides agree (an AI weighs it, a human answers an offer).
## Either side may cut the supply and resume what it cut; a war cuts every
## contract between the two. A military unit can blow up the pipes on its tile:
## in peace that is sabotage, and the victims may find out who did it.

const KINDS: Array[String] = ["oil", "gas"]
const SEA: String = "sea"


static func _r(world: World, key: String, default: Variant) -> Variant:
	return world.data.rule("pipelines." + key, default)


static func _ri(world: World, key: String, default: int) -> int:
	return int(_r(world, key, default))


# ---------------------------------------------------------------- data helpers

static func layer_of(kind: String) -> String:
	return "pipeline_" + kind


static func is_pipeline(imp: Dictionary) -> bool:
	return str(imp.get("layer", "")).begins_with("pipeline_")


## The resource a kind of pipe carries ("oil" -> oil, "gas" -> natural_gas).
static func resource_of(world: World, kind: String) -> String:
	for r: Dictionary in world.data.all("resources"):
		if str(r.get("pipeline", "")) == kind:
			return str(r["id"])
	return ""


static func kind_of_resource(world: World, rid: String) -> String:
	return str(world.data.find("resources", rid).get("pipeline", ""))


## Pipe kinds on a cell.
static func kinds_at(world: World, cell: Vector2i) -> Array[String]:
	var out: Array[String] = []
	for k: String in KINDS:
		if not world.map.improvement_at(cell, layer_of(k)).is_empty():
			out.append(k)
	return out


static func has_terminal(world: World, c: City, kind: String) -> bool:
	for b: String in c.buildings:
		if str(world.data.find("buildings", b).get("pipeline_terminal", "")) == kind:
			return true
	return false


## Market price of one unit of a resource a turn (gold).
static func market_price(world: World, rid: String) -> int:
	var prices: Dictionary = _r(world, "base_price", {})
	return int(prices.get(rid, 5))


## May `pid` lay pipes on land owned by `owner`?
static func may_cross(world: World, pid: int, owner: int) -> bool:
	if owner < 0 or owner == pid:
		return true
	if world.player(pid).is_at_war(owner):
		return false
	if Diplomacy.open_borders(world, pid, owner):
		return true
	for d: Dictionary in world.supply_deals:
		var s: int = int(d["seller"])
		var b: int = int(d["buyer"])
		if (s == pid and b == owner) or (s == owner and b == pid):
			return true
	return false


# ---------------------------------------------------------------- networks and flows

static func _key(world: World) -> int:
	return world.turn * 1000003 + world.pipe_version * 1009 + world.cities.size() * 7 \
		+ world.map.improvements.size() * 13 + world.supply_deals.size() * 101


## Everything about the current flows, cached until pipes, cities, contracts or
## the turn change:
##   city:   city id -> { oil: units, gas: units } delivered to the city
##   deal:   contract id -> units delivered this turn
##   group:  kind -> { cell -> group key } for every pipe cell
##   cities: kind -> { group key -> [city id] }
##   spare:  kind -> { group key -> { player id -> units left after contracts } }
##   output: kind -> { player id -> units from own sources }
static func flows(world: World) -> Dictionary:
	var k: int = _key(world)
	if int(world._pipe_cache.get("key", -1)) != k:
		world._pipe_cache.clear()
		world._pipe_cache["key"] = k
		world._pipe_cache["flows"] = _compute(world)
	return world._pipe_cache["flows"]


static func _find(parent: Dictionary, x: String) -> String:
	var root: String = x
	while parent.has(root) and str(parent[root]) != root:
		root = parent[root]
	var y: String = x
	while parent.has(y) and str(parent[y]) != root:
		var next: String = parent[y]
		parent[y] = root
		y = next
	return root


static func _union(parent: Dictionary, a: String, b: String) -> void:
	if not parent.has(a):
		parent[a] = a
	if not parent.has(b):
		parent[b] = b
	var ra: String = _find(parent, a)
	var rb: String = _find(parent, b)
	if ra != rb:
		# Keep the smaller key as root so the result does not depend on order.
		if ra < rb:
			parent[rb] = ra
		else:
			parent[ra] = rb


static func _compute(world: World) -> Dictionary:
	var out: Dictionary = {"city": {}, "deal": {}, "group": {}, "cities": {}, "spare": {}, "output": {}}
	var city_ids: Array = world.cities.keys()
	city_ids.sort()
	for kind: String in KINDS:
		var layer: String = layer_of(kind)
		var rid: String = resource_of(world, kind)
		# Label connected pipe cells.
		var comp: Dictionary = {}
		var n := 0
		for cell: Vector2i in world.map.improvements:
			if comp.has(cell) or world.map.improvement_at(cell, layer).is_empty():
				continue
			var stack: Array[Vector2i] = [cell]
			comp[cell] = n
			while not stack.is_empty():
				var c: Vector2i = stack.pop_back()
				for nb: Vector2i in world.map.neighbors(c):
					var w: Vector2i = world.map.wrap_cell(nb)
					if world.map.in_bounds(w) and not comp.has(w) and not world.map.improvement_at(w, layer).is_empty():
						comp[w] = n
						stack.append(w)
			n += 1
		var parent: Dictionary = {}
		for i: int in n:
			parent["p%d" % i] = "p%d" % i
		# Cities join the networks next to their center and districts.
		for cid: int in city_ids:
			var city: City = world.cities[cid]
			var ck: String = "c%d" % cid
			parent[ck] = ck
			var cells: Array[Vector2i] = [city.cell]
			for dc: Vector2i in city.districts:
				cells.append(dc)
			for cc: Vector2i in cells:
				if comp.has(cc):
					_union(parent, ck, "p%d" % int(comp[cc]))
				for nb2: Vector2i in world.map.neighbors(cc):
					var w2: Vector2i = world.map.wrap_cell(nb2)
					if comp.has(w2):
						_union(parent, ck, "p%d" % int(comp[w2]))
			if has_terminal(world, city, kind):
				_union(parent, ck, SEA)
		var groups: Dictionary = {}
		for gc: Vector2i in comp:
			groups[gc] = _find(parent, "p%d" % int(comp[gc]))
		var group_cities: Dictionary = {}
		for cid2: int in city_ids:
			var g: String = _find(parent, "c%d" % cid2)
			if not group_cities.has(g):
				group_cities[g] = []
			(group_cities[g] as Array).append(cid2)
		# Sources: deposits with a pipe of their kind, by owner.
		var supply: Dictionary = {}   # group -> { pid -> units }
		var output: Dictionary = {}
		var per: int = _ri(world, "units_per_source", 1)
		for sc: Vector2i in world.map.resources:
			if str(world.map.resources[sc]) != rid or not comp.has(sc):
				continue
			var own: int = world.owner_at(sc)
			if own < 0 or not Deposits.yields_bonus(world, own, sc):
				continue
			var sg: String = groups[sc]
			if not supply.has(sg):
				supply[sg] = {}
			supply[sg][own] = int(supply[sg].get(own, 0)) + per
			output[own] = int(output.get(own, 0)) + per
		# Contracts first, in the order they were signed.
		var received: Dictionary = {}   # city id -> units
		for d: Dictionary in world.supply_deals:
			if str(d["res"]) != rid:
				continue
			var did: int = int(d["id"])
			out["deal"][did] = 0
			var seller: int = int(d["seller"])
			var buyer: int = int(d["buyer"])
			if str(d["state"]) != "active" or world.player(seller) == null or world.player(buyer) == null \
					or world.player(seller).is_at_war(buyer):
				continue
			var want: int = int(d["units"])
			var gkeys: Array = supply.keys()
			gkeys.sort()
			for g2: String in gkeys:
				if want <= 0:
					break
				var have: int = int(supply[g2].get(seller, 0))
				if have <= 0:
					continue
				var buyer_cities: Array[int] = _owned(world, group_cities.get(g2, []), buyer)
				if buyer_cities.is_empty():
					continue
				var take: int = mini(want, have)
				supply[g2][seller] = have - take
				want -= take
				out["deal"][did] = int(out["deal"][did]) + take
				_spread(received, buyer_cities, take)
		# What is left goes to the owner's own cities in the group.
		var spare: Dictionary = {}
		for g3: String in supply:
			spare[g3] = (supply[g3] as Dictionary).duplicate()
			for pid: int in supply[g3]:
				var left: int = int(supply[g3][pid])
				var mine: Array[int] = _owned(world, group_cities.get(g3, []), pid)
				if left > 0 and not mine.is_empty():
					_spread(received, mine, left)
		for cid3: int in received:
			if not out["city"].has(cid3):
				out["city"][cid3] = {}
			out["city"][cid3][kind] = int(received[cid3])
		out["group"][kind] = groups
		out["cities"][kind] = group_cities
		out["spare"][kind] = spare
		out["output"][kind] = output
	return out


static func _owned(world: World, ids: Array, pid: int) -> Array[int]:
	var out: Array[int] = []
	for cid: int in ids:
		var c: City = world.city(cid)
		if c != null and c.owner == pid:
			out.append(cid)
	return out


## Hands `units` out one by one to the cities that have the fewest so far.
static func _spread(received: Dictionary, ids: Array[int], units: int) -> void:
	for i: int in units:
		var best: int = ids[0]
		for cid: int in ids:
			if int(received.get(cid, 0)) < int(received.get(best, 0)):
				best = cid
		received[best] = int(received.get(best, 0)) + 1


## Units of a kind delivered to a city this turn.
static func city_units(world: World, c: City, kind: String) -> int:
	return int((flows(world)["city"] as Dictionary).get(c.id, {}).get(kind, 0))


## Production a city gets from oil.
static func city_shields(world: World, c: City) -> int:
	var units: int = mini(city_units(world, c, "oil"), _ri(world, "max_units_per_city", 4))
	return units * _ri(world, "oil_shields", 2)


## Energy a city gets from gas.
static func city_power(world: World, c: City) -> int:
	var units: int = mini(city_units(world, c, "gas"), _ri(world, "max_units_per_city", 4))
	return units * _ri(world, "gas_power", 2)


## Resources a player gets through supply contracts that deliver this turn.
static func imported(world: World, pid: int) -> Dictionary:
	var out: Dictionary = {}
	var delivered: Dictionary = flows(world)["deal"]
	for d: Dictionary in world.supply_deals:
		if int(d["buyer"]) == pid and int(delivered.get(int(d["id"]), 0)) > 0:
			out[str(d["res"])] = true
	return out


## Units of a resource a player produces from piped deposits.
static func output_of(world: World, pid: int, kind: String) -> int:
	return int((flows(world)["output"] as Dictionary).get(kind, {}).get(pid, 0))


## Spare units `seller` could deliver to `buyer` now (after its contracts).
static func reachable_spare(world: World, seller: int, buyer: int, kind: String) -> int:
	var f: Dictionary = flows(world)
	var spare: Dictionary = f["spare"].get(kind, {})
	var gc: Dictionary = f["cities"].get(kind, {})
	var total := 0
	for g: String in spare:
		if int(spare[g].get(seller, 0)) > 0 and not _owned(world, gc.get(g, []), buyer).is_empty():
			total += int(spare[g][seller])
	return total


static func deal(world: World, id: int) -> Dictionary:
	for d: Dictionary in world.supply_deals:
		if int(d["id"]) == id:
			return d
	return {}


static func _has_deal(world: World, seller: int, buyer: int, rid: String) -> bool:
	for d: Dictionary in world.supply_deals:
		if int(d["seller"]) == seller and int(d["buyer"]) == buyer and str(d["res"]) == rid:
			return true
	return false


static func deals_of(world: World, pid: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for d: Dictionary in world.supply_deals:
		if int(d["seller"]) == pid or int(d["buyer"]) == pid:
			out.append(d)
	return out


## Attitude from supply contracts between a and b (both directions).
static func attitude_part(world: World, a: int, b: int) -> int:
	var n := 0
	for d: Dictionary in world.supply_deals:
		var s: int = int(d["seller"])
		var bu: int = int(d["buyer"])
		if str(d["state"]) == "active" and ((s == a and bu == b) or (s == b and bu == a)):
			n += 1
	return mini(n * _ri(world, "deal_attitude", 5), _ri(world, "deal_attitude_max", 10))


# ---------------------------------------------------------------- turn

## Once a round: buyers pay for what was delivered; contracts of players who
## are gone are dropped; a buyer who cannot pay is cut off.
static func update(world: World) -> void:
	var f: Dictionary = flows(world)
	var delivered: Dictionary = f["deal"]
	for i: int in range(world.supply_deals.size() - 1, -1, -1):
		var d: Dictionary = world.supply_deals[i]
		var seller: Player = world.player(int(d["seller"]))
		var buyer: Player = world.player(int(d["buyer"]))
		if seller == null or buyer == null or not seller.alive or not buyer.alive:
			world.supply_deals.remove_at(i)
			continue
		var units: int = int(delivered.get(int(d["id"]), 0))
		d["delivered"] = units
		if str(d["state"]) != "active" or units <= 0:
			continue
		var bill: int = units * int(d["price"])
		if buyer.gold < bill:
			d["state"] = "cut"
			d["cut_by"] = buyer.id
			d["delivered"] = 0
			world.message(buyer.id, "msg_supply_unpaid", [world.civ_key(seller.id), "resources:" + str(d["res"])])
			world.message(seller.id, "msg_supply_unpaid_seller", [world.civ_key(buyer.id), "resources:" + str(d["res"])])
			continue
		buyer.gold -= bill
		seller.gold += bill
	world.pipe_version += 1


## A war cuts every contract between the two and drops their offers.
static func on_war(world: World, a: int, b: int) -> void:
	for d: Dictionary in world.supply_deals:
		var s: int = int(d["seller"])
		var bu: int = int(d["buyer"])
		if (s == a and bu == b) or (s == b and bu == a):
			if str(d["state"]) == "active":
				d["state"] = "cut"
				d["cut_by"] = -1
	for i: int in range(world.supply_offers.size() - 1, -1, -1):
		var o: Dictionary = world.supply_offers[i]
		if (int(o["from"]) == a and int(o["to"]) == b) or (int(o["from"]) == b and int(o["to"]) == a):
			world.supply_offers.remove_at(i)
	world.pipe_version += 1


# ---------------------------------------------------------------- contracts

## Offers:
##   { type: "new", from, to, res, seller, buyer, units, price }
##   { type: "price", from, to, deal, price }
## Returns "accepted", "refused", "pending" (waiting for a human) or "invalid".
static func propose(world: World, offer: Dictionary) -> String:
	var o: Dictionary = offer.duplicate()
	o["from"] = int(o["from"])
	o["to"] = int(o["to"])
	if not _valid(world, o):
		return "invalid"
	var to: Player = world.player(int(o["to"]))
	if to.human:
		for w: Dictionary in world.supply_offers:
			if int(w["from"]) == int(o["from"]) and int(w["to"]) == int(o["to"]) and str(w["type"]) == str(o["type"]) \
					and int(w.get("deal", -1)) == int(o.get("deal", -1)) and str(w.get("res", "")) == str(o.get("res", "")):
				return "pending"
		world.supply_offers.append(o)
		world.event.emit("supply_offer", {"from": int(o["from"]), "to": int(o["to"])})
		return "pending"
	if ai_accepts(world, int(o["to"]), o):
		_apply(world, o)
		return "accepted"
	Diplomacy.remember(world, int(o["from"]), int(o["to"]), "refused", -2, 10)
	return "refused"


static func _valid(world: World, o: Dictionary) -> bool:
	var a: int = int(o["from"])
	var b: int = int(o["to"])
	if a == b or world.player(a) == null or world.player(b) == null or world.player(a).is_at_war(b):
		return false
	match str(o["type"]):
		"new":
			var s: int = int(o["seller"])
			var bu: int = int(o["buyer"])
			if not ((s == a and bu == b) or (s == b and bu == a)):
				return false
			if kind_of_resource(world, str(o["res"])).is_empty() or int(o["units"]) <= 0 or int(o["price"]) < 0:
				return false
			return true
		"price":
			var d: Dictionary = deal(world, int(o["deal"]))
			if d.is_empty() or int(o["price"]) < 0 or int(o["price"]) == int(d["price"]):
				return false
			return (int(d["seller"]) == a and int(d["buyer"]) == b) or (int(d["seller"]) == b and int(d["buyer"]) == a)
	return false


static func _apply(world: World, o: Dictionary) -> void:
	var a: int = int(o["from"])
	var b: int = int(o["to"])
	match str(o["type"]):
		"new":
			world.pipe_next_id += 1
			world.supply_deals.append({
				"id": world.pipe_next_id, "res": str(o["res"]), "seller": int(o["seller"]), "buyer": int(o["buyer"]),
				"units": int(o["units"]), "price": int(o["price"]), "since": world.turn,
				"state": "active", "cut_by": -1, "delivered": 0,
			})
			world.message(a, "msg_supply_signed", [world.civ_key(b), "resources:" + str(o["res"]), int(o["units"]), int(o["price"])])
			world.message(b, "msg_supply_signed", [world.civ_key(a), "resources:" + str(o["res"]), int(o["units"]), int(o["price"])])
			Diplomacy.remember(world, a, b, "deal", _ri(world, "deal_memory", 5), 30)
			Diplomacy.remember(world, b, a, "deal", _ri(world, "deal_memory", 5), 30)
		"price":
			var d: Dictionary = deal(world, int(o["deal"]))
			var old: int = int(d["price"])
			d["price"] = int(o["price"])
			world.message(a, "msg_supply_price", [world.civ_key(b), "resources:" + str(d["res"]), old, int(d["price"])])
			world.message(b, "msg_supply_price", [world.civ_key(a), "resources:" + str(d["res"]), old, int(d["price"])])
	world.pipe_version += 1
	world.event.emit("supply_changed", {"a": a, "b": b})
	world.changed.emit()


## A human answers an offer from the list world.supply_offers.
static func answer_offer(world: World, index: int, accept: bool) -> void:
	if index < 0 or index >= world.supply_offers.size():
		return
	var o: Dictionary = world.supply_offers[index]
	world.supply_offers.remove_at(index)
	if accept and _valid(world, o):
		_apply(world, o)
	else:
		Diplomacy.remember(world, int(o["from"]), int(o["to"]), "refused", -2, 10)
		world.message(int(o["from"]), "msg_supply_refused", [world.civ_key(int(o["to"]))])


## What a unit is worth to a buyer (more when it has none of its own).
static func buyer_value(world: World, pid: int, rid: String) -> int:
	var v: int = market_price(world, rid)
	if not Trade.own_resources(world, pid).has(rid):
		v = v * _ri(world, "need_pct", 150) / 100
	return v


## Whether an AI agrees to an offer.
static func ai_accepts(world: World, who: int, o: Dictionary) -> bool:
	var other: int = int(o["from"]) if int(o["to"]) == who else int(o["to"])
	var att: int = Diplomacy.attitude_value(world, who, other)
	if att <= int(world.data.rule("diplomacy.refuse_below", -50)):
		return false
	var slack: int = att / _ri(world, "attitude_per_gold", 10)
	var rid: String
	var seller: int
	var price: int = int(o["price"])
	if str(o["type"]) == "new":
		rid = str(o["res"])
		seller = int(o["seller"])
		if seller == who and reachable_spare(world, who, other, kind_of_resource(world, rid)) < int(o["units"]):
			return false
	else:
		var d: Dictionary = deal(world, int(o["deal"]))
		rid = str(d["res"])
		seller = int(d["seller"])
		var old: int = int(d["price"])
		if (seller == who and price > old) or (seller != who and price < old):
			return true
	if seller == who:
		return price >= market_price(world, rid) * _ri(world, "ai_sell_min_pct", 90) / 100 - slack
	return price <= buyer_value(world, who, rid) + slack


## Cuts the supply of a contract (seller stops pumping or buyer refuses it).
static func cut(world: World, deal_id: int, by: int) -> bool:
	var d: Dictionary = deal(world, deal_id)
	if d.is_empty() or str(d["state"]) != "active" or not (int(d["seller"]) == by or int(d["buyer"]) == by):
		return false
	d["state"] = "cut"
	d["cut_by"] = by
	d["delivered"] = 0
	var other: int = int(d["buyer"]) if int(d["seller"]) == by else int(d["seller"])
	var hurt: int = _ri(world, "cut_memory_seller", 25) if int(d["seller"]) == by else _ri(world, "cut_memory_buyer", 10)
	Diplomacy.remember(world, other, by, "supply_cut", -hurt, _ri(world, "cut_memory_turns", 30))
	world.message(other, "msg_supply_cut", [world.civ_key(by), "resources:" + str(d["res"])])
	world.message(by, "msg_supply_cut_self", [world.civ_key(other), "resources:" + str(d["res"])])
	world.pipe_version += 1
	world.event.emit("supply_changed", {"a": by, "b": other})
	world.changed.emit()
	return true


## Resumes a supply this side cut (or one a war cut, once there is peace).
static func resume(world: World, deal_id: int, by: int) -> bool:
	var d: Dictionary = deal(world, deal_id)
	if d.is_empty() or str(d["state"]) != "cut" or not (int(d["seller"]) == by or int(d["buyer"]) == by):
		return false
	if not (int(d["cut_by"]) == by or int(d["cut_by"]) == -1):
		return false
	if world.player(int(d["seller"])).is_at_war(int(d["buyer"])):
		return false
	var other: int = int(d["buyer"]) if int(d["seller"]) == by else int(d["seller"])
	if world.player(other).gold < 0:
		return false
	d["state"] = "active"
	d["cut_by"] = -1
	world.message(other, "msg_supply_resumed", [world.civ_key(by), "resources:" + str(d["res"])])
	world.pipe_version += 1
	world.event.emit("supply_changed", {"a": by, "b": other})
	world.changed.emit()
	return true


## Tears a contract up.
static func cancel(world: World, deal_id: int, by: int) -> bool:
	for i: int in world.supply_deals.size():
		var d: Dictionary = world.supply_deals[i]
		if int(d["id"]) != deal_id or not (int(d["seller"]) == by or int(d["buyer"]) == by):
			continue
		var other: int = int(d["buyer"]) if int(d["seller"]) == by else int(d["seller"])
		if str(d["state"]) == "active":
			Diplomacy.remember(world, other, by, "supply_cut", -_ri(world, "cancel_memory", 10), _ri(world, "cut_memory_turns", 30))
		world.supply_deals.remove_at(i)
		world.message(other, "msg_supply_cancelled", [world.civ_key(by), "resources:" + str(d["res"])])
		world.pipe_version += 1
		world.event.emit("supply_changed", {"a": by, "b": other})
		world.changed.emit()
		return true
	return false


# ---------------------------------------------------------------- sabotage

static func can_sabotage(world: World, u: Unit) -> bool:
	if u == null or u.moves_left <= 0 or u.transport >= 0 or world.domain_of(u) == "air":
		return false
	if GameData.int_of(world.unit_def(u), "attack") <= 0:
		return false
	return not kinds_at(world, u.cell).is_empty() or not world.map.improvement_at(u.cell, PowerGrid.LINE).is_empty()


## Blows up the pipes on the unit's tile. Returns the players hurt by it.
static func sabotage(world: World, uid: int) -> Array[int]:
	var hurt: Array[int] = []
	var u: Unit = world.unit(uid)
	if not can_sabotage(world, u):
		return hurt
	var cell: Vector2i = world.map.wrap_cell(u.cell)
	var f: Dictionary = flows(world)
	var victims: Dictionary = {}
	var own: int = world.owner_at(cell)
	if own >= 0:
		victims[own] = true
	for kind: String in kinds_at(world, cell):
		var g: String = str((f["group"].get(kind, {}) as Dictionary).get(cell, ""))
		var gc: Array = f["cities"].get(kind, {}).get(g, [])
		for cid: int in gc:
			var c: City = world.city(cid)
			if c != null:
				victims[c.owner] = true
		for sc: Vector2i in world.map.resources:
			if str((f["group"].get(kind, {}) as Dictionary).get(sc, "")) == g and world.owner_at(sc) >= 0:
				victims[world.owner_at(sc)] = true
		world.map.set_improvement(cell, layer_of(kind), "")
	if not world.map.improvement_at(cell, PowerGrid.LINE).is_empty():
		var lc: City = world.city(world.tile_city_id(cell))
		if lc != null:
			victims[lc.owner] = true
		world.map.set_improvement(cell, PowerGrid.LINE, "")
	u.moves_left = 0
	u.done = true
	world.pipe_version += 1
	var hidden: bool = world.has_ability(u, "submerged")
	var pct: int = _ri(world, "sabotage_exposed_submerged_pct", 25) if hidden else _ri(world, "sabotage_exposed_pct", 60)
	for v: int in victims:
		if v == u.owner or world.player(v) == null or world.player(v).barbarian:
			continue
		hurt.append(v)
		if world.player(v).is_at_war(u.owner):
			world.message(v, "msg_pipe_blown_war", [world.civ_key(u.owner)])
		elif world.rng.randi_range(1, 100) <= pct:
			Diplomacy.remember(world, v, u.owner, "pipeline_sabotage", -_ri(world, "sabotage_memory", 35), _ri(world, "sabotage_memory_turns", 50))
			world.message(v, "msg_pipe_sabotage_known", [world.civ_key(u.owner)])
		else:
			world.message(v, "msg_pipe_sabotage_unknown")
	world.message(u.owner, "msg_pipe_blown_self")
	world.event.emit("pipeline_sabotaged", {"cell": cell, "owner": u.owner, "victims": hurt})
	world.changed.emit()
	return hurt


# ---------------------------------------------------------------- AI

## An AI sells spare oil and gas it can deliver, renegotiates prices far from
## the market, and cuts supplies to civilizations it hates.
static func ai_turn(world: World, pid: int) -> void:
	var p: Player = world.player(pid)
	if p == null or p.human or p.barbarian:
		return
	var hate: int = _ri(world, "ai_cut_below", -40)
	for d: Dictionary in deals_of(world, pid):
		var other: int = int(d["buyer"]) if int(d["seller"]) == pid else int(d["seller"])
		var att: int = Diplomacy.attitude_value(world, pid, other)
		var rid: String = str(d["res"])
		if str(d["state"]) == "active" and int(d["seller"]) == pid and att < hate:
			cut(world, int(d["id"]), pid)
		elif str(d["state"]) == "cut" and (int(d["cut_by"]) == pid or int(d["cut_by"]) == -1) and att >= 0:
			resume(world, int(d["id"]), pid)
		elif str(d["state"]) == "active" and world.rng.randi_range(1, 100) <= _ri(world, "ai_renegotiate_pct", 20):
			var m: int = market_price(world, rid)
			var price: int = int(d["price"])
			if int(d["seller"]) == pid and price * 100 < m * _ri(world, "ai_raise_below_pct", 80):
				propose(world, {"type": "price", "from": pid, "to": other, "deal": int(d["id"]), "price": m})
			elif int(d["buyer"]) == pid and price * 100 > m * _ri(world, "ai_lower_above_pct", 130):
				propose(world, {"type": "price", "from": pid, "to": other, "deal": int(d["id"]), "price": m})
	for other2: int in p.met.keys():
		var o: Player = world.player(other2)
		if o == null or not o.alive or o.barbarian or p.is_at_war(other2):
			continue
		if world.rng.randi_range(1, 100) > _ri(world, "ai_offer_pct", 25):
			continue
		if Diplomacy.attitude_value(world, pid, other2) < 0:
			continue
		for kind: String in KINDS:
			var spare: int = reachable_spare(world, pid, other2, kind)
			var rid2: String = resource_of(world, kind)
			if spare <= 0 or _has_deal(world, pid, other2, rid2):
				continue
			var units: int = mini(spare, _ri(world, "ai_offer_units", 2))
			var price2: int = market_price(world, rid2) * _ri(world, "ai_offer_pct_price", 110) / 100
			propose(world, {"type": "new", "from": pid, "to": other2, "res": rid2, "seller": pid, "buyer": other2,
				"units": units, "price": price2})
			break


## Where an AI pipe crew should work next: [cell, improvement id] or [].
## Lays a pipe from each own piped-or-not deposit to the nearest own city when
## the deposit is not linked to one yet.
static func ai_pipe_job(world: World, pid: int, from: Vector2i) -> Array:
	var ck: String = "job:%d" % pid
	var f: Dictionary = flows(world)
	if not world._pipe_cache.has(ck):
		world._pipe_cache[ck] = _plan_jobs(world, pid, f)
	var jobs: Array = world._pipe_cache[ck]
	var best: Array = []
	var best_d := 1 << 30
	for j: Array in jobs:
		var c: Vector2i = j[0]
		if not world.map.improvement_at(c, layer_of(str(j[2]))).is_empty() or not world.units_at(c).is_empty() and from != c:
			continue
		var dd: int = world.map.distance(from, c)
		if dd < best_d:
			best_d = dd
			best = [c, str(j[1])]
	return best


static func _plan_jobs(world: World, pid: int, f: Dictionary) -> Array:
	var jobs: Array = []
	var p: Player = world.player(pid)
	for kind: String in KINDS:
		var imp_id: String = _land_pipe(world, kind)
		if imp_id.is_empty() or not p.knows(str(world.data.find("improvements", imp_id).get("requires_tech", ""))):
			continue
		var rid: String = resource_of(world, kind)
		var groups: Dictionary = f["group"].get(kind, {})
		var gcities: Dictionary = f["cities"].get(kind, {})
		for sc: Vector2i in world.map.resources:
			if str(world.map.resources[sc]) != rid or world.owner_at(sc) != pid or not Deposits.yields_bonus(world, pid, sc):
				continue
			var linked: Array = gcities.get(str(groups.get(sc, "")), []) if groups.has(sc) else []
			if _owned(world, linked, pid).is_empty():
				for c: Vector2i in _path_to_city(world, pid, sc, kind, imp_id, pid):
					jobs.append([c, imp_id, kind])
				continue
			# Linked at home: reach a friendly neighbour without this resource, to sell to it.
			for other: int in p.met.keys():
				var o: Player = world.player(other)
				if o == null or not o.alive or o.barbarian or p.is_at_war(other) or Trade.own_resources(world, other).has(rid):
					continue
				if Diplomacy.attitude_value(world, pid, other) < _ri(world, "ai_export_attitude", 10) or not _owned(world, linked, other).is_empty():
					continue
				for c2: Vector2i in _path_to_city(world, pid, sc, kind, imp_id, other):
					jobs.append([c2, imp_id, kind])
	return jobs


## A sea terminal worth building in the city: one for a kind the city already
## gets by pipe (to export) or a kind the player lacks (to import); "" if none.
static func ai_terminal(world: World, c: City) -> String:
	for b: Dictionary in world.data.all("buildings"):
		var kind: String = str(b.get("pipeline_terminal", ""))
		if kind.is_empty() or c.has_building(str(b["id"])) or not world.can_produce(c, "building", str(b["id"])):
			continue
		var rid: String = resource_of(world, kind)
		if city_units(world, c, kind) > 0 or not Trade.has_resource(world, c.owner, rid):
			for other: City in world.cities.values():
				if other.owner != c.owner and has_terminal(world, other, kind):
					return str(b["id"])
			if city_units(world, c, kind) > 0:
				return str(b["id"])
	return ""


static func _land_pipe(world: World, kind: String) -> String:
	for imp: Dictionary in world.data.all("improvements"):
		if str(imp.get("pipeline", "")) == kind and not bool(imp.get("subsea", false)):
			return str(imp["id"])
	return ""


## Cells without a pipe on the shortest pipeable path from a deposit to a cell
## next to a city of `target` (breadth first, within a radius). The path may
## cross the target's land when `pid` may lay pipes there.
static func _path_to_city(world: World, pid: int, start: Vector2i, kind: String, imp_id: String, target: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var terrain: Array = world.data.find("improvements", imp_id).get("terrain", [])
	var radius: int = _ri(world, "ai_path_radius", 8)
	var cross: bool = target != pid and may_cross(world, pid, target)
	var prev: Dictionary = {start: start}
	var queue: Array[Vector2i] = [start]
	var goal := Vector2i(-1, -1)
	var head := 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		var done := false
		for nb: Vector2i in world.map.neighbors(c):
			var w: Vector2i = world.map.wrap_cell(nb)
			var city: City = world.city_at(w)
			if city == null:
				city = world.district_city(w)
			if city != null and city.owner == target:
				goal = c
				done = true
				break
		if done:
			break
		for nb2: Vector2i in world.map.neighbors(c):
			var w2: Vector2i = world.map.wrap_cell(nb2)
			if not world.map.in_bounds(w2) or prev.has(w2) or world.map.distance(start, w2) > radius:
				continue
			if not terrain.has(world.map.terrain_at(w2)) or world.city_at(w2) != null or not world.district_id_at(w2).is_empty():
				continue
			var o2: int = world.owner_at(w2)
			if o2 >= 0 and o2 != pid and not (cross and o2 == target):
				continue
			prev[w2] = c
			queue.append(w2)
	if goal.x < 0:
		return out
	var cur: Vector2i = goal
	while true:
		if world.map.improvement_at(cur, layer_of(kind)).is_empty():
			out.append(cur)
		if cur == start:
			break
		cur = prev[cur]
	return out


# ---------------------------------------------------------------- save

static func to_dict(world: World) -> Dictionary:
	return {"deals": world.supply_deals.duplicate(true), "offers": world.supply_offers.duplicate(true), "next_id": world.pipe_next_id}


static func load_dict(world: World, d: Dictionary) -> void:
	world.pipe_next_id = int(d.get("next_id", 0))
	for dd: Dictionary in d.get("deals", []):
		var x: Dictionary = dd.duplicate()
		for k: String in ["id", "seller", "buyer", "units", "price", "since", "cut_by", "delivered"]:
			x[k] = int(x.get(k, -1 if k == "cut_by" else 0))
		x["res"] = str(x["res"])
		x["state"] = str(x.get("state", "active"))
		world.supply_deals.append(x)
	for od: Dictionary in d.get("offers", []):
		var y: Dictionary = od.duplicate()
		for k2: String in ["from", "to", "seller", "buyer", "units", "price", "deal"]:
			if y.has(k2):
				y[k2] = int(y[k2])
		world.supply_offers.append(y)
