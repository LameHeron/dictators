class_name Tourism
extends RefCounted
## Tourism (rules.tourism): wonders, natural wonders on your land, great works
## and some buildings draw visitors every turn; the Internet and open borders
## multiply it. Each player keeps a running total of tourism and of culture;
## a cultural victory compares one civilization's tourism with the others' culture.


static func per_turn(world: World, pid: int) -> int:
	var t := 0
	for c: City in world.cities_of(pid):
		for b: String in c.buildings:
			t += GameData.int_of(world.data.find("buildings", b), "tourism")
	var seen: Dictionary = {}
	for cell: Vector2i in world.map.natural_wonders:
		var id: String = str(world.map.natural_wonders[cell])
		if world.owner_at(cell) == pid and not seen.has(id):
			seen[id] = true
			t += world.data.rule_int("tourism.natural_wonder", 3)
	t += world.player(pid).great_works * world.data.rule_int("tourism.great_work", 2)
	var pct := 100
	for tech: String in (world.data.rule("tourism.tech_pct", {}) as Dictionary):
		if world.player(pid).knows(tech):
			pct += int(world.data.rule("tourism.tech_pct", {})[tech])
	for other: Player in world.alive_players():
		if other.id != pid and not other.barbarian and Diplomacy.open_borders(world, pid, other.id):
			pct += world.data.rule_int("tourism.open_borders_pct", 10)
	return t * pct / 100


static func update(world: World, pid: int, culture: int) -> void:
	var p: Player = world.player(pid)
	p.culture_total += maxi(0, culture)
	p.tourism_total += per_turn(world, pid)
