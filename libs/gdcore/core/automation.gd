class_name Automation
extends RefCounted
## Automated units of human players, run at the start of each of their turns
## (World._begin_player_turn) and right when the order is given:
##   activity "explore"     - scouts, ships and other units walk toward unknown land
##                            until nothing is left to discover nearby
##   activity "auto_survey" - geologists (units with survey) survey own land first,
##                            then unclaimed explored land, to their survey depth
## A unit stops (activity "") with a message when its work is done or an enemy
## comes near, so the player gets it back.

const EXPLORE: String = "explore"
const SURVEY: String = "auto_survey"


static func can_explore(world: World, u: Unit) -> bool:
	if u == null or u.transport >= 0:
		return false
	var d: String = world.domain_of(u)
	return d in ["land", "sea"] and not world.has_ability(u, "found_city") and not world.has_ability(u, "build_improvements") \
		and not world.has_ability(u, "great_person") and not Religion.is_religious(world, u)


static func can_auto_survey(world: World, u: Unit) -> bool:
	return u != null and u.transport < 0 and not world.unit_def(u).get("survey", {}).is_empty() and world.domain_of(u) == "land"


## Gives the order and runs it right away.
static func start(world: World, uid: int, activity: String) -> bool:
	var u: Unit = world.unit(uid)
	if activity == EXPLORE and not can_explore(world, u):
		return false
	if activity == SURVEY and not can_auto_survey(world, u):
		return false
	u.activity = activity
	u.fortified = false
	u.goto_path.clear()
	run_unit(world, u)
	world.changed.emit()
	return true


## Runs every automated unit of a player.
static func run(world: World, pid: int) -> void:
	var ids: Array[int] = []
	for u: Unit in world.units_of(pid):
		if u.activity in [EXPLORE, SURVEY]:
			ids.append(u.id)
	for uid: int in ids:
		var u2: Unit = world.unit(uid)
		if u2 != null and u2.moves_left > 0:
			run_unit(world, u2)


static func run_unit(world: World, u: Unit) -> void:
	if u.activity == EXPLORE:
		explore(world, u)
	elif u.activity == SURVEY:
		survey(world, u)


static func _stop(world: World, u: Unit, key: String) -> void:
	u.activity = ""
	u.goto_path.clear()
	world.message(u.owner, key, ["units:" + u.type])


static func _danger(world: World, u: Unit) -> bool:
	if world.is_military(u):
		return false
	for c: Vector2i in world.map.cells_in_radius(u.cell, 1):
		if world.has_enemy_unit(c, u.owner):
			return true
	return false


## Unknown cells within 2 of a cell.
static func _unknown_near(world: World, p: Player, cell: Vector2i) -> int:
	var n := 0
	for c: Vector2i in world.map.cells_in_radius(cell, 2):
		if p.visibility[world.map.index_of(c)] == Player.VIS_UNKNOWN:
			n += 1
	return n


## Steps toward the most unknown nearby; when the neighborhood is known, heads
## for the nearest explored cell that borders the unknown.
static func explore(world: World, u: Unit) -> void:
	var p: Player = world.player(u.owner)
	var guard := 0
	while guard < 12:
		guard += 1
		var cur: Unit = world.unit(u.id)
		if cur == null or cur.moves_left <= 0 or cur.activity != EXPLORE:
			return
		if _danger(world, cur):
			_stop(world, cur, "msg_auto_danger")
			return
		if not cur.goto_path.is_empty():
			if not world.continue_goto(cur.id):
				cur = world.unit(u.id)
				if cur != null:
					cur.goto_path.clear()
			cur = world.unit(u.id)
			if cur == null:
				return
			cur.activity = EXPLORE
			continue
		var best := Vector2i(-1, -1)
		var best_score := 0
		for n: Vector2i in world.map.neighbors(cur.cell):
			var wn: Vector2i = world.map.wrap_cell(n)
			if world.step_cost(cur, cur.cell, wn) < 0 or world.blocked_for(cur, wn) or world.city_at(wn) != null and world.city_at(wn).owner != cur.owner:
				continue
			var score: int = _unknown_near(world, p, wn) * 10
			if score > 0:
				score += world.rng.randi_range(0, 5)
			if score > best_score:
				best_score = score
				best = wn
		if best_score > 0:
			if world.move_unit(cur.id, best) != "moved":
				return
			continue
		var far: Vector2i = _frontier(world, cur)
		if far.x < 0:
			_stop(world, cur, "msg_explore_done")
			return
		if not world.set_goto(cur.id, far):
			_stop(world, cur, "msg_explore_done")
			return
		cur = world.unit(u.id)
		if cur == null:
			return
		cur.activity = EXPLORE


## Nearest reachable explored cell next to the unknown (searching outward).
static func _frontier(world: World, u: Unit) -> Vector2i:
	var p: Player = world.player(u.owner)
	var domain: String = world.domain_of(u)
	for r: int in range(2, 16):
		var best := Vector2i(-1, -1)
		var best_d := 999
		for c: Vector2i in world.map.cells_in_radius(u.cell, r):
			var d: int = world.map.distance(u.cell, c)
			if d < r - 1 or d >= best_d:
				continue
			if p.visibility[world.map.index_of(c)] == Player.VIS_UNKNOWN:
				continue
			if (domain == "land") != world.is_land(c):
				continue
			if _unknown_near(world, p, c) == 0 or world.blocked_for(u, c):
				continue
			if world.city_at(c) != null and world.city_at(c).owner != u.owner:
				continue
			best = c
			best_d = d
		if best.x >= 0 and not Pathfinder.find(world, u, best).is_empty():
			return best
	return Vector2i(-1, -1)


## Surveys own land first, then unclaimed explored land, to the unit's depth.
static func survey(world: World, u: Unit) -> void:
	var p: Player = world.player(u.owner)
	var depth: int = int(world.unit_def(u).get("survey", {}).get("depth", 1))
	var cur: Unit = world.unit(u.id)
	if cur == null or cur.moves_left <= 0:
		return
	if _danger(world, cur):
		_stop(world, cur, "msg_auto_danger")
		return
	if _wants_survey(world, p, cur.cell, depth):
		world.survey(cur.id)
		return
	var target: Vector2i = _survey_target(world, cur, depth)
	if target.x < 0:
		_stop(world, cur, "msg_survey_done")
		return
	if not world.set_goto(cur.id, target):
		_stop(world, cur, "msg_survey_done")
		return
	cur = world.unit(u.id)
	if cur == null:
		return
	cur.activity = SURVEY
	if cur.cell == target and cur.moves_left > 0:
		world.survey(cur.id)


static func _wants_survey(world: World, p: Player, cell: Vector2i, depth: int) -> bool:
	if not world.is_land(cell) or int(p.surveyed.get(cell, -1)) >= depth:
		return false
	var own: int = world.owner_at(cell)
	return own == p.id or own == World.NO_OWNER


## Best cell to survey next: unsurveyed own land beats unclaimed land, closer beats farther.
## A survey covers a radius, so cells with more unsurveyed land around win.
static func _survey_target(world: World, u: Unit, depth: int) -> Vector2i:
	var p: Player = world.player(u.owner)
	var radius: int = int(world.unit_def(u).get("survey", {}).get("radius", 1))
	var best := Vector2i(-1, -1)
	var best_score := -1
	for c: Vector2i in world.map.cells_in_radius(u.cell, 12):
		if p.visibility[world.map.index_of(c)] == Player.VIS_UNKNOWN or not _wants_survey(world, p, c, depth):
			continue
		if world.blocked_for(u, c) or world.has_enemy_unit(c, u.owner):
			continue
		var gain := 0
		for c2: Vector2i in world.map.cells_in_radius(c, radius):
			if _wants_survey(world, p, c2, depth):
				gain += 1
		var score: int = gain * 4 - world.map.distance(u.cell, c) * 3 + (20 if world.owner_at(c) == p.id else 0)
		if score > best_score:
			best_score = score
			best = c
	return best
