class_name Congress
extends RefCounted
## The World Congress (rules.congress): founded once enough civilizations reach
## its era, it meets every few turns and votes on resolutions that change the
## rules for everyone for a while (ban nuclear weapons, climate accords, world
## games, arms limitation, free trade, science cooperation). Votes are weighted
## by allies, trade and size; voting with the majority earns diplomatic points.


static func _r(world: World, key: String, default: Variant) -> Variant:
	return world.data.rule("congress." + key, default)


static func founded(world: World) -> bool:
	return int(world.congress.get("founded", -1)) >= 0


static func resolution(world: World, id: String) -> Dictionary:
	for r: Dictionary in _r(world, "resolutions", []):
		if str(r.get("id", "")) == id:
			return r
	return {}


static func active(world: World, id: String) -> bool:
	for a: Dictionary in world.congress.get("active", []):
		if str(a["id"]) == id and int(a["until"]) > world.turn:
			return true
	return false


## Effects every civilization gets from the resolutions in force.
static func effects(world: World) -> Array:
	var out: Array = []
	for a: Dictionary in world.congress.get("active", []):
		if int(a["until"]) > world.turn:
			for e: Dictionary in resolution(world, str(a["id"])).get("effects", []):
				var d: Dictionary = e.duplicate()
				d["source_type"] = "congress"
				d["source"] = str(a["id"])
				out.append(d)
	return out


## Weight of a player's vote.
static func votes(world: World, pid: int) -> int:
	var n: int = 1 + Diplomacy.allies_of(world, pid).size()
	n += Trade.routes_of(world, pid).size() / 3
	n += world.cities_of(pid).size() / 5
	return n


static func update(world: World) -> void:
	if not founded(world):
		var era: String = str(_r(world, "era", "atomic"))
		var count := 0
		for p: Player in world.alive_players():
			if not p.barbarian and world.era_index(p.era) >= world.era_index(era):
				count += 1
		if count >= int(_r(world, "founders", 2)):
			world.congress["founded"] = world.turn
			world.congress["next"] = world.turn + 1
			world.message(-1, "msg_congress_founded", [])
			world.record(-1, "hist_congress", [])
			world.event.emit("congress_founded", {})
		return
	if not world.congress.has("session") and world.turn >= int(world.congress.get("next", 0)):
		_open_session(world)
	elif world.congress.has("session"):
		_close_session(world)


## Puts two resolutions not in force to the vote. AIs vote at once; humans
## answer in the congress window before the session closes next round.
static func _open_session(world: World) -> void:
	var pool: Array = []
	for r: Dictionary in _r(world, "resolutions", []):
		if not active(world, str(r["id"])):
			pool.append(str(r["id"]))
	for i: int in range(pool.size() - 1, 0, -1):
		var j: int = world.rng.randi_range(0, i)
		var t: Variant = pool[i]
		pool[i] = pool[j]
		pool[j] = t
	var items: Array = pool.slice(0, 2)
	var ballots: Dictionary = {}
	for p: Player in world.alive_players():
		if p.barbarian:
			continue
		var mine: Dictionary = {}
		if not p.human:
			for id: String in items:
				mine[id] = ai_vote(world, p.id, id)
				# Diplomats side with the majority so far to earn points.
				if p.ai_goal == "diplomacy":
					var yes := 0
					var no := 0
					for k: String in ballots:
						if (ballots[k] as Dictionary).has(id):
							if bool(ballots[k][id]):
								yes += votes(world, int(k))
							else:
								no += votes(world, int(k))
					if yes != no:
						mine[id] = yes > no
		ballots[str(p.id)] = mine
	world.congress["session"] = {"items": items, "ballots": ballots, "opened": world.turn}
	world.event.emit("congress_session", {"items": items})


static func vote(world: World, pid: int, id: String, yes: bool) -> void:
	if not world.congress.has("session"):
		return
	var b: Dictionary = world.congress["session"]["ballots"]
	var mine: Dictionary = b.get(str(pid), {})
	mine[id] = yes
	b[str(pid)] = mine


static func _close_session(world: World) -> void:
	var s: Dictionary = world.congress["session"]
	world.congress.erase("session")
	var dvp: Dictionary = world.congress.get("dvp", {})
	var turns: int = int(_r(world, "duration", 30)) * world.speed_pct() / 100
	for id: String in s["items"]:
		var yes := 0
		var no := 0
		for k: String in s["ballots"]:
			var bal: Dictionary = s["ballots"][k]
			if not bal.has(id) or world.player(int(k)) == null or not world.player(int(k)).alive:
				continue
			if bool(bal[id]):
				yes += votes(world, int(k))
			else:
				no += votes(world, int(k))
		var passed: bool = yes > no
		if passed:
			var act: Array = world.congress.get("active", [])
			act.append({"id": id, "until": world.turn + turns})
			world.congress["active"] = act
		for k2: String in s["ballots"]:
			var bal2: Dictionary = s["ballots"][k2]
			if bal2.has(id) and bool(bal2[id]) == passed:
				dvp[k2] = int(dvp.get(k2, 0)) + 1
		world.message(-1, "msg_congress_passed" if passed else "msg_congress_failed", ["str:res_" + id, yes, no])
		world.event.emit("congress_vote", {"id": id, "passed": passed})
	world.congress["dvp"] = dvp
	world.congress["next"] = world.turn + int(_r(world, "every", 30)) * world.speed_pct() / 100


static func points(world: World, pid: int) -> int:
	return int((world.congress.get("dvp", {}) as Dictionary).get(str(pid), 0))


## How an AI votes: by what the resolution does to it.
static func ai_vote(world: World, pid: int, id: String) -> bool:
	var p: Player = world.player(pid)
	match id:
		"ban_nukes":
			return not Trade.has_resource(world, pid, "uranium")
		"climate_accord":
			var mine := 0.0
			var all := 0.0
			for src: Array in world.heat_sources:
				if src[3] == "industry":
					all += float(src[1])
					var c: City = world.city(world.tile_city_id(src[0] as Vector2i))
					if c != null and c.owner == pid:
						mine += float(src[1])
			return all <= 0.0 or mine / all < 0.4
		"arms_limitation":
			var best := 0
			for o: Player in world.alive_players():
				if o.id != pid and not o.barbarian:
					best = maxi(best, world.military_strength(o.id))
			return world.military_strength(pid) < best
		"world_games":
			return p.civics.size() >= 10
		"free_trade":
			return Trade.routes_of(world, pid).size() >= 2
		"science_cooperation":
			return true
	return world.rng.randi_range(0, 1) == 1
