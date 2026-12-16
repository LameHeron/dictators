class_name Victory
extends RefCounted
## The five ways to win (rules.victory): conquest and score live in World;
## science is the Mars Colony project; here are culture (your tourism beats
## every other civilization's culture), religion (your religion leads in every
## civilization) and diplomacy (enough points in the World Congress).


static func _r(world: World, key: String, default: Variant) -> Variant:
	return world.data.rule("victory." + key, default)


static func _rivals(world: World, pid: int) -> Array[Player]:
	var out: Array[Player] = []
	for p: Player in world.alive_players():
		if p.id != pid and not p.barbarian:
			out.append(p)
	return out


## Progress toward each victory for a player, 0..1 (for the UI and the AI).
static func progress(world: World, pid: int) -> Dictionary:
	var p: Player = world.player(pid)
	var out: Dictionary = {}
	# Culture: our tourism against the strongest rival culture.
	var top_culture := 1
	for o: Player in _rivals(world, pid):
		top_culture = maxi(top_culture, o.culture_total)
	out["culture"] = clampf(float(p.tourism_total) / (float(top_culture) * float(_r(world, "culture_ratio_pct", 50)) / 100.0), 0.0, 1.0)
	# Religion: share of civilizations where our religion leads.
	var rivals: Array[Player] = _rivals(world, pid)
	if p.religion.is_empty() or rivals.is_empty():
		out["religion"] = 0.0
	else:
		var won := 0
		for o2: Player in rivals:
			if _leads(world, o2.id, p.religion):
				won += 1
		if _leads(world, pid, p.religion):
			won += 1
		out["religion"] = float(won) / float(rivals.size() + 1)
	out["diplomacy"] = clampf(float(Congress.points(world, pid)) / float(_r(world, "diplomatic_points", 10)), 0.0, 1.0)
	var steps := 0
	for pr: String in ["satellite_launch", "moon_landing", "space_colony"]:
		if p.projects.has(pr):
			steps += 1
	out["science"] = float(steps) / 3.0
	return out


## Whether a religion is followed by more than half of a player's cities.
static func _leads(world: World, pid: int, rel: String) -> bool:
	var cs: Array[City] = world.cities_of(pid)
	if cs.is_empty():
		return true
	var n := 0
	for c: City in cs:
		if c.religion == rel:
			n += 1
	return n * 2 > cs.size()


## Checked once a round.
static func check(world: World) -> void:
	if world.game_over or world.turn < int(_r(world, "min_turn", 150)) * world.speed_pct() / 100:
		return
	for p: Player in world.alive_players():
		if p.barbarian:
			continue
		var pr: Dictionary = progress(world, p.id)
		var cera: String = str(_r(world, "culture_era", "modern"))
		if float(pr["culture"]) >= 1.0 and p.tourism_total > 0 and not _rivals(world, p.id).is_empty() \
				and world.era_index(p.era) >= world.era_index(cera):
			world._win(p.id, "culture")
			return
		if float(pr["religion"]) >= 1.0:
			world._win(p.id, "religion")
			return
		if float(pr["diplomacy"]) >= 1.0:
			world._win(p.id, "diplomacy")
			return
