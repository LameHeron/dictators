class_name Revolts
extends RefCounted
## Revolts on disloyal populated tiles. When a tile's loyalty and its city's
## support are both low, it may rise each round: bandits, or during a war the
## militia of the enemy the tile is loyal to. Bandits belong to a hidden
## "barbarians" player that is at war with everyone, never takes a turn and is
## moved here once a round: they pillage improvements, sack undefended cities
## and scatter after a while. All numbers come from rules.revolts.


static func r(world: World, key: String, default: float) -> float:
	return float(world.data.rule("revolts." + key, default))


## The bandits' player id, creating the player the first time.
static func bandit_player(world: World) -> int:
	for p: Player in world.players:
		if p.barbarian:
			return p.id
	var b := Player.new()
	b.id = world.players.size()
	b.civ = "barbarians"
	b.barbarian = true
	b.alive = false
	b.color = Color.html(str(world.data.find("civilizations", "barbarians").get("color", "#202020")))
	b.visibility.resize(world.map.size())
	b.visibility.fill(Player.VIS_VISIBLE)
	world.players.append(b)
	for p2: Player in world.players:
		if p2 != b:
			p2.at_war[b.id] = world.turn
			b.at_war[p2.id] = world.turn
	return b.id


## Chance in percent that a tile revolts this round (0 when it cannot).
static func revolt_chance(world: World, cell: Vector2i) -> float:
	if not world.tile_loyalty.has(cell) or not TileLoyalty.is_populated(world, cell):
		return 0.0
	var c: City = TileLoyalty.city_of(world, cell)
	if c == null or c.support >= int(r(world, "city_below", 30)):
		return 0.0
	if int(world.tile_loyalty[cell]) >= int(r(world, "loyalty_below", 15)):
		return 0.0
	var base: float = r(world, "war_pct", 6.0) if world.in_war(c.owner) else r(world, "peace_pct", 3.0)
	return maxf(0.0, base * float(100 + StatePolicy.total(world, c.owner, "revolt_pct")) / 100.0)


## Who rises: the enemy's militia when the tile is loyal to a country at war
## with its owner (half the time), otherwise bandits.
static func rebel_side(world: World, cell: Vector2i) -> int:
	var owner: int = world.owner_at(cell)
	var pull: int = int(world.tile_pull.get(cell, -1))
	if pull >= 0 and world.player(owner).is_at_war(pull) and world.player(pull).alive:
		if world.rng.randi_range(1, 100) <= int(r(world, "militia_pct", 50)):
			return pull
	return bandit_player(world)


## The strongest land unit the tile owner's era allows (rebels use what is around).
static func rebel_unit(world: World, tech_owner: int) -> String:
	var best := "warriors"
	var best_attack := -1
	var p: Player = world.player(tech_owner)
	for ud: Dictionary in world.data.all("units"):
		if str(ud.get("domain", "land")) != "land" or GameData.int_of(ud, "attack") <= 0:
			continue
		if (ud.get("abilities", []) as Array).size() > 0 or bool(ud.get("heavy", false)):
			continue
		var req: String = str(ud.get("requires_tech", ""))
		if not req.is_empty() and not p.knows(req):
			continue
		if GameData.int_of(ud, "attack") > best_attack:
			best_attack = GameData.int_of(ud, "attack")
			best = ud["id"]
	return best


## A free land cell for rebels: the tile itself, or a neighbor without units of others.
static func _spawn_cell(world: World, cell: Vector2i, side: int) -> Vector2i:
	var options: Array[Vector2i] = [cell]
	options.append_array(world.map.neighbors(cell))
	for c: Vector2i in options:
		if not world.is_land(c) or world.city_at(c) != null:
			continue
		var free := true
		for u: Unit in world.units_at(c):
			if u.owner != side:
				free = false
		if free:
			return c
	return Vector2i(-1, -1)


## Rolls revolts on every populated tile; returns the number of revolts.
static func update_all(world: World) -> int:
	var count := 0
	for cell: Vector2i in world.tile_loyalty.keys():
		var pct: float = revolt_chance(world, cell)
		if pct <= 0.0 or world.rng.randf() * 100.0 >= pct:
			continue
		var owner: int = world.owner_at(cell)
		var side: int = rebel_side(world, cell)
		var at: Vector2i = _spawn_cell(world, cell, side)
		if at.x < 0:
			continue
		var n: int = 1 + (1 if TileLoyalty.population(world, cell) >= 3 else 0)
		var kind: String = rebel_unit(world, owner)
		for i: int in n:
			var u: Unit = world.create_unit(kind, side, at)
			if world.player(side).barbarian:
				world.bandit_since[u.id] = world.turn
		world.tile_loyalty[cell] = mini(100, int(world.tile_loyalty[cell]) + int(r(world, "loyalty_reset", 20)))
		var city: City = TileLoyalty.city_of(world, cell)
		var city_name: String = city.name if city != null else "?"
		if world.player(side).barbarian:
			world.message(owner, "msg_bandits", [city_name])
		else:
			world.message(owner, "msg_militia", [city_name, world.civ_key(side)])
		world.event.emit("revolt", {"cell": cell, "owner": owner, "side": side, "units": n})
		count += 1
	return count


## Moves every bandit: attack a weaker unit next to it, sack an undefended city
## next to it, pillage the improvement it stands on, otherwise walk toward the
## nearest improved tile or city of a country. Old bands scatter.
static func move_bandits(world: World) -> void:
	var bid := -1
	for p: Player in world.players:
		if p.barbarian:
			bid = p.id
	if bid < 0:
		return
	var life: int = int(r(world, "bandit_turns", 15))
	for u: Unit in world.units_of(bid):
		if world.turn - int(world.bandit_since.get(u.id, world.turn)) >= life:
			world.bandit_since.erase(u.id)
			world.remove_unit(u.id)
			continue
		u.moves_left = world.full_moves(u)
		var guard := 0
		while world.unit(u.id) != null and u.moves_left > 0 and guard < 4:
			guard += 1
			if not _bandit_step(world, u):
				break
	for uid: int in world.bandit_since.keys():
		if world.unit(uid) == null:
			world.bandit_since.erase(uid)


static func _bandit_step(world: World, u: Unit) -> bool:
	# Fight a weaker neighbor.
	for n: Vector2i in world.map.neighbors(u.cell):
		if world.has_enemy_unit(n, u.owner) and Combat.win_chance(world, u, n) >= 0.5:
			world.move_unit(u.id, n)
			return false
	# Sack an undefended city next door.
	for n2: Vector2i in world.map.neighbors(u.cell):
		var c: City = world.city_at(n2)
		if c != null and not world.has_enemy_unit(n2, u.owner):
			_sack(world, c)
			# Loot taken, the band scatters.
			world.bandit_since.erase(u.id)
			world.remove_unit(u.id)
			return false
	# Pillage where it stands.
	var own: int = world.owner_at(u.cell)
	if own >= 0 and not world.map.improvement_at(u.cell, "land").is_empty():
		var imp: String = world.map.improvement_at(u.cell, "land")
		world.map.set_improvement(u.cell, "land", "")
		world.message(own, "msg_pillaged", ["improvements:" + imp])
		u.moves_left = 0
		return false
	# Walk toward the nearest improved tile or city.
	var target := Vector2i(-1, -1)
	var best := 999
	for cell: Vector2i in world.map.cells_in_radius(u.cell, 5):
		if world.owner_at(cell) < 0:
			continue
		if world.map.improvement_at(cell, "land").is_empty() and world.city_at(cell) == null:
			continue
		var d: int = world.map.distance(cell, u.cell)
		if d > 0 and d < best:
			best = d
			target = cell
	if target.x < 0:
		return false
	var step := Vector2i(-1, -1)
	var step_d := 999
	for n3: Vector2i in world.map.neighbors(u.cell):
		if not world.is_land(n3) or world.city_at(n3) != null or world.blocked_for(u, n3):
			continue
		var d2: int = world.map.distance(n3, target)
		if d2 < step_d:
			step_d = d2
			step = n3
	if step.x < 0 or step_d >= best:
		return false
	return world.move_unit(u.id, step) == "moved"


## Bandits sack a city: it loses a citizen and the owner a share of gold.
static func _sack(world: World, c: City) -> void:
	var p: Player = world.player(c.owner)
	var loot: int = p.gold * int(r(world, "sack_gold_pct", 25)) / 100
	p.gold -= loot
	if c.size > 1:
		c.size -= 1
		Economy.auto_assign(world, c)
	world.message(c.owner, "msg_sacked", [c.name, loot])
	world.event.emit("sacked", {"city": c.id, "gold": loot})
