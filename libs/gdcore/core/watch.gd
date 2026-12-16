class_name WatchPosts
extends RefCounted
## Watch posts: signal fires and watchtowers (tile improvements on layer
## `watch` with `vision`). They stand on their own layer, so a tile keeps its
## farm, mine, plantation, road or power plant next to the post.
##
## Vision: a post shows its owner every cell within its `vision` radius (plus
## rules.watch.elevated_bonus on hills and mountains), like a unit that never
## leaves. A post belongs to the owner of its tile or, on unowned land, to the
## player who built it (world.watch["owner"]).
##
## Signals: at the start of its owner's turn a post that sees an enemy unit
## (a civilization at war, or bandits) is lit. The fire is passed on to every
## other post of the same owner within `signal_range` (a chain), and every
## city of the owner within `signal_range` of a lit post is warned: the player
## gets a message, sentries in the chain wake up, and units in a warned city
## defend with rules.watch.alert_defense_pct until the owner's next turn.
##
## An enemy land unit stepping on a post at war burns it down.

const LAYER: String = "watch"


static func _ri(world: World, key: String, default: int) -> int:
	return int(world.data.rule("watch." + key, default))


static func _state(world: World, key: String) -> Dictionary:
	if not world.watch.has(key):
		world.watch[key] = {}
	return world.watch[key]


## The watch post definition standing on a cell ({} when there is none).
static func post_at(world: World, cell: Vector2i) -> Dictionary:
	var id: String = world.map.improvement_at(cell, LAYER)
	if id.is_empty():
		return {}
	return world.data.find("improvements", id)


static func post_owner(world: World, cell: Vector2i) -> int:
	var own: int = world.owner_at(cell)
	if own >= 0:
		return own
	return int(_state(world, "owner").get(world.map.wrap_cell(cell), -1))


## How far a post sees: its own vision plus the elevation bonus.
static func vision_radius(world: World, cell: Vector2i, imp: Dictionary = {}) -> int:
	if imp.is_empty():
		imp = post_at(world, cell)
	var r: int = GameData.int_of(imp, "vision")
	if r <= 0:
		return 0
	if (world.data.rule("vision.elevated_terrain", []) as Array).has(world.map.terrain_at(cell)):
		r += _ri(world, "elevated_bonus", 1)
	return r


## Cells with a post of the player: { cell -> improvement definition }.
static func posts_of(world: World, pid: int) -> Dictionary:
	var out: Dictionary = {}
	for c: Vector2i in world.map.improvements:
		var id: String = str((world.map.improvements[c] as Dictionary).get(LAYER, ""))
		if id.is_empty() or post_owner(world, c) != pid:
			continue
		out[c] = world.data.find("improvements", id)
	return out


## Adds the cells the player's posts see to `vis` (called by World.update_visibility).
static func reveal(world: World, pid: int, vis: PackedByteArray, now_visible: PackedInt32Array) -> void:
	var posts: Dictionary = posts_of(world, pid)
	for c: Vector2i in posts:
		for c2: Vector2i in world.map.cells_in_radius(c, vision_radius(world, c, posts[c])):
			var idx: int = world.map.index_of(c2)
			if vis[idx] != Player.VIS_VISIBLE:
				vis[idx] = Player.VIS_VISIBLE
				now_visible.append(idx)


static func on_built(world: World, cell: Vector2i, imp: Dictionary, pid: int) -> void:
	if str(imp.get("layer", "")) == LAYER:
		_state(world, "owner")[world.map.wrap_cell(cell)] = pid


## True when the post on a cell burns: it saw an enemy or got the signal.
static func is_lit(world: World, cell: Vector2i) -> bool:
	return _state(world, "lit").has(world.map.wrap_cell(cell))


## Units in the city defend better when it was warned since the owner's last turn.
static func is_alerted(world: World, city: City) -> bool:
	return city != null and _state(world, "alert").has(city.id)


## Defense bonus in percent for a unit on a cell (the post's own walls and the
## warning of a city).
static func defense_pct(world: World, cell: Vector2i) -> int:
	var pct := 0
	var imp: Dictionary = post_at(world, cell)
	if not imp.is_empty():
		pct += GameData.int_of(imp, "defense_pct")
	if is_alerted(world, world.city_at(cell)):
		pct += _ri(world, "alert_defense_pct", 25)
	return pct


static func _sees_enemy(world: World, pid: int, cell: Vector2i, r: int) -> bool:
	for c: Vector2i in world.map.cells_in_radius(cell, r):
		if world.has_enemy_unit(c, pid):
			return true
	return false


## Lights the posts of a player that see enemies, passes the signal along
## the chain and warns cities. Returns the warned city ids.
static func update(world: World, pid: int) -> Array[int]:
	var lit: Dictionary = _state(world, "lit")
	var alert: Dictionary = _state(world, "alert")
	var posts: Dictionary = posts_of(world, pid)
	var was_lit: Dictionary = {}
	for c: Vector2i in lit.keys():
		if int(lit[c]) == pid:
			was_lit[c] = true
			lit.erase(c)
	var was_alert: Dictionary = {}
	for cid: int in alert.keys():
		var ac: City = world.city(cid)
		if ac == null or ac.owner == pid:
			if ac != null:
				was_alert[cid] = true
			alert.erase(cid)
	# Posts that see an enemy themselves.
	var queue: Array[Vector2i] = []
	for c2: Vector2i in posts:
		if _sees_enemy(world, pid, c2, vision_radius(world, c2, posts[c2])):
			lit[c2] = pid
			queue.append(c2)
	var first: Array[Vector2i] = queue.duplicate()
	# The fire goes from post to post.
	while not queue.is_empty():
		var at: Vector2i = queue.pop_front()
		var reach: int = GameData.int_of(posts[at], "signal_range")
		for other: Vector2i in posts:
			if lit.has(other) or world.map.distance(at, other) > reach:
				continue
			lit[other] = pid
			queue.append(other)
	var warned: Array[int] = []
	for c3: Vector2i in lit:
		if int(lit[c3]) != pid:
			continue
		var reach2: int = GameData.int_of(posts.get(c3, {}), "signal_range")
		for city: City in world.cities_of(pid):
			if not alert.has(city.id) and world.map.distance(c3, city.cell) <= reach2:
				alert[city.id] = world.turn
				warned.append(city.id)
		# Sentries along the chain stand up.
		for c4: Vector2i in world.map.cells_in_radius(c3, 1):
			for u: Unit in world.units_at(c4):
				if u.owner == pid and u.activity == "sentry":
					u.activity = ""
	for c5: Vector2i in posts:
		if lit.has(c5) != was_lit.has(c5):
			world.map.touch(c5)
	# Tell the player about cities newly warned, and where the enemy was seen.
	for cid2: int in warned:
		if not was_alert.has(cid2):
			var wc: City = world.city(cid2)
			world.message(pid, "msg_signal_fires", [wc.name])
			world.event.emit("signal_fires", {"city": cid2, "owner": pid, "posts": first.size()})
	return warned


## An enemy land unit on a post burns it down.
static func on_enter(world: World, u: Unit, cell: Vector2i) -> void:
	var imp: Dictionary = post_at(world, cell)
	if imp.is_empty() or world.domain_of(u) != "land" or not world.is_military(u):
		return
	var own: int = post_owner(world, cell)
	if own < 0 or own == u.owner or not world.player(u.owner).is_at_war(own):
		return
	var c: Vector2i = world.map.wrap_cell(cell)
	world.map.set_improvement(c, LAYER, "")
	_state(world, "owner").erase(c)
	_state(world, "lit").erase(c)
	world.message(own, "msg_post_burned", ["improvements:" + str(imp["id"])])
	world.message(u.owner, "msg_post_destroyed", ["improvements:" + str(imp["id"])])
	world.event.emit("post_burned", {"cell": c, "id": imp["id"], "owner": own, "by": u.owner})


# ---------------------------------------------------------------- AI

## A post a worker could put on a cell: a watchtower (or a signal fire before
## masonry) on a hill or mountain near the border, when no post of the player
## already watches it.
static func ai_post(world: World, probe: Unit, cell: Vector2i) -> String:
	if not (world.data.rule("vision.elevated_terrain", []) as Array).has(world.map.terrain_at(cell)):
		return ""
	if not world.map.improvement_at(cell, LAYER).is_empty():
		return ""
	var spacing: int = _ri(world, "ai_spacing", 4)
	for c: Vector2i in posts_of(world, probe.owner):
		if world.map.distance(c, cell) < spacing:
			return ""
	var best := ""
	var best_v := 0
	for imp: Dictionary in world.data.all("improvements"):
		if str(imp.get("layer", "")) != LAYER:
			continue
		var v: int = GameData.int_of(imp, "vision")
		if v > best_v and world.can_build_improvement(probe, str(imp["id"])):
			best = str(imp["id"])
			best_v = v
	return best


# ---------------------------------------------------------------- save

static func to_dict(world: World) -> Dictionary:
	var owners: Array = []
	var own: Dictionary = _state(world, "owner")
	for c: Vector2i in own:
		owners.append([c.x, c.y, int(own[c])])
	var lit: Array = []
	var ls: Dictionary = _state(world, "lit")
	for c2: Vector2i in ls:
		lit.append([c2.x, c2.y, int(ls[c2])])
	var alert: Array = []
	var al: Dictionary = _state(world, "alert")
	for cid: int in al:
		alert.append([cid, int(al[cid])])
	return {"owner": owners, "lit": lit, "alert": alert}


static func load_dict(world: World, d: Dictionary) -> void:
	world.watch = {"owner": {}, "lit": {}, "alert": {}}
	for e: Array in d.get("owner", []):
		world.watch["owner"][Vector2i(int(e[0]), int(e[1]))] = int(e[2])
	for e2: Array in d.get("lit", []):
		world.watch["lit"][Vector2i(int(e2[0]), int(e2[1]))] = int(e2[2])
	for e3: Array in d.get("alert", []):
		world.watch["alert"][int(e3[0])] = int(e3[1])
