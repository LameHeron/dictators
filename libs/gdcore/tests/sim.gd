extends SceneTree
## Developer tool: runs an all-AI game and prints stats.
## godot --headless --path apps/desktop -s res://addons/gdcore/tests/sim.gd -- <turns> <seed>

func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var turns: int = int(args[0]) if args.size() > 0 else 150
	var seed_: int = int(args[1]) if args.size() > 1 else 1
	var data: GameData = GameData.from_file("res://assets/build/data.json")
	var preset: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/build/generators/continents.json"))
	var t0: int = Time.get_ticks_msec()
	var m: HexMap = MapGenerator.generate(data, preset, seed_, 80, 50)
	print("map generated in %d ms" % (Time.get_ticks_msec() - t0))
	var w := World.new()
	var civs: Array[String] = ["romans", "greeks", "mongols", "egyptians"]
	var humans: Array[bool] = [false, false, false, false]
	w.setup(data, m, civs, humans, seed_)
	w.ai = AIPlayer.new()
	w.event.connect(func(kind: String, _info: Dictionary) -> void:
		if kind == "city_defected":
			defections += 1
		elif kind == "tile_defected":
			tile_flips += 1
		elif kind == "revolt":
			revolts += 1
		elif kind == "terrain_changed":
			living[str(_info.get("from", "")) + ">" + str(_info.get("to", ""))] = int(living.get(str(_info.get("from", "")) + ">" + str(_info.get("to", "")), 0)) + 1
		elif kind == "fire":
			living["fires"] = int(living.get("fires", 0)) + 1
		elif kind == "volcano":
			living["volcano_" + str(_info["kind"])] = int(living.get("volcano_" + str(_info["kind"]), 0)) + 1
		elif kind == "trade_route":
			living["routes_opened"] = int(living.get("routes_opened", 0)) + 1
		elif kind == "trade_route_lost":
			living["routes_lost"] = int(living.get("routes_lost", 0)) + 1
		elif kind == "air_lost":
			living["air_lost"] = int(living.get("air_lost", 0)) + 1
		elif kind == "combat" and str(_info.get("attacker_type", "")) in ["fighter", "bomber"]:
			living["air_strikes"] = int(living.get("air_strikes", 0)) + 1
		elif kind == "congress_vote":
			living["congress_votes"] = int(living.get("congress_votes", 0)) + 1
		elif kind == "nuke":
			living["nukes"] = int(living.get("nukes", 0)) + 1
		elif kind == "deal":
			living["deals"] = int(living.get("deals", 0)) + 1
		elif kind == "great_person":
			living["great_people"] = int(living.get("great_people", 0)) + 1
		elif kind == "great_person_acted":
			living["gp_" + str(_info["action"])] = int(living.get("gp_" + str(_info["action"]), 0)) + 1
		elif kind == "era":
			var key: String = str(_info["era"])
			if not era_entry.has(key):
				era_entry[key] = "turn %d (%s)" % [w.turn, w.year()])
	w.start_game()
	t0 = Time.get_ticks_msec()
	for i: int in turns:
		if w.game_over:
			break
		w.end_turn()
		# "war" as the third argument: every met pair goes to war from turn 100.
		if args.size() > 2 and args[2] == "war" and w.turn >= 100 and w.turn % 10 == 0:
			for a: Player in w.players:
				for b: int in a.met:
					w.declare_war(a.id, b)
		# "unrest" as the fourth argument: knock support down from turn 100 to stress revolts.
		if args.size() > 3 and args[3] == "unrest" and w.turn >= 100 and w.turn % 5 == 0:
			for c: City in w.cities.values():
				c.support = 5
			for cell: Vector2i in w.tile_loyalty:
				w.tile_loyalty[cell] = 0
		if w.turn % 25 == 0:
			_report(w, t0)
	_report(w, t0)
	print("game over: %s winner %d (%s), cities defected: %d" % [w.game_over, w.winner, w.victory, defections])
	print("living map: %s; emissions %.0f, warming %.2f C" % [str(living), w.emissions, w.warming])
	var types: Dictionary = {}
	for uu: Unit in w.units.values():
		types[uu.type] = int(types.get(uu.type, 0)) + 1
	print("units at the end: %s" % str(types))
	var held: Dictionary = {}
	for pl: Player in w.players:
		if pl.alive and not pl.barbarian:
			held[pl.civ] = Trade.own_resources(w, pl.id).keys()
	print("resources held: %s" % str(held))
	for pl4: Player in w.players:
		if pl4.alive and not pl4.barbarian:
			print("  %s industry: wafers %d/turn, chips %d/turn (held %s), integrated circuits %s" % [pl4.civ, Industry.output_of(w, pl4.id, "silicon_wafers"),
				Industry.output_of(w, pl4.id, "microchips"), Trade.has_resource(w, pl4.id, "microchips"), pl4.knows("integrated_circuits")])
	for pl2: Player in w.players:
		if pl2.alive and not pl2.barbarian:
			print("  %s knows flight %s, advanced_flight %s, techs %d, at war %s" % [pl2.civ, pl2.knows("flight"), pl2.knows("advanced_flight"), pl2.techs.size(), str(pl2.at_war.keys())])
	var treaty_kinds: Dictionary = {}
	for t: Dictionary in w.treaties:
		treaty_kinds[t["kind"]] = int(treaty_kinds.get(t["kind"], 0)) + 1
	print("treaties at the end: %s" % str(treaty_kinds))
	print("projects %s, congress %s" % [str(w.projects_done), str(w.congress.get("dvp", {}))])
	for pl3: Player in w.players:
		if pl3.alive and not pl3.barbarian:
			print("  %s tourism %d culture %d great works %d" % [pl3.civ, pl3.tourism_total, pl3.culture_total, pl3.great_works])
	var plantations := 0
	for c: Vector2i in w.map.improvements:
		if w.map.improvement_at(c, "land").begins_with("plantation_"):
			plantations += 1
	var wonder_tiles := 0
	for cc: City in w.cities.values():
		wonder_tiles += cc.wonder_tiles.size()
	var pipes: Dictionary = {}
	for pc: Vector2i in w.map.improvements:
		for pk: String in Pipelines.KINDS:
			if not w.map.improvement_at(pc, Pipelines.layer_of(pk)).is_empty():
				pipes[pk] = int(pipes.get(pk, 0)) + 1
	var supplies: PackedStringArray = []
	for sd: Dictionary in w.supply_deals:
		supplies.append("%s %d->%d %dx%d %s" % [sd["res"], int(sd["seller"]), int(sd["buyer"]), int(sd["units"]), int(sd["price"]), sd["state"]])
	print("pipe tiles %s, supply contracts: %s" % [str(pipes), ", ".join(supplies)])
	print("trade routes %d, plantations %d, wonders built %d (on tiles %d), natural wonders found %d" % [w.trade_routes.size(), plantations, w.wonders.size(), wonder_tiles, w.wonder_finders.size()])
	for e: String in w.era_ids():
		if era_entry.has(e):
			print("  first into %s: %s" % [e, era_entry[e]])
	quit(0)


var defections := 0
var living: Dictionary = {}      # living map event counts
var era_entry: Dictionary = {}   # era id -> first entry "turn N (year)"
var tile_flips := 0
var revolts := 0


func _low_tiles(w: World) -> String:
	var n := 0
	var lo := 100
	var sum := 0
	var border := 0
	for c: Vector2i in w.tile_loyalty:
		var v: int = int(w.tile_loyalty[c])
		sum += v
		lo = mini(lo, v)
		if v < 40:
			n += 1
		if int(w.tile_pull.get(c, -1)) >= 0:
			border += 1
	return "<40: %d, min %d, avg %d, pulled %d" % [n, lo, sum / maxi(1, w.tile_loyalty.size()), border]


func _wars(w: World) -> int:
	var n := 0
	for p: Player in w.players:
		n += p.at_war.size()
	return n / 2


func _report(w: World, t0: int) -> void:
	var total := 0
	var low := 0
	for c: City in w.cities.values():
		total += c.support
		if c.support < 30:
			low += 1
	print("--- turn %d year %d (%d ms) avg support %d, below 30: %d, defected %d, tiles flipped %d, revolts %d, populated %d (%s), wars %d" % [w.turn, w.year(), Time.get_ticks_msec() - t0, total / maxi(1, w.cities.size()), low, defections, tile_flips, revolts, w.tile_loyalty.size(), _low_tiles(w), _wars(w)])
	for p: Player in w.players:
		var pop := 0
		var dists := 0
		var blds := 0
		for c: City in w.cities_of(p.id):
			pop += c.size
			dists += c.districts.size()
			blds += c.buildings.size()
		print("  %s alive=%s cities=%d pop=%d units=%d techs=%d civics=%d gold=%d gov=%s rel=%s dist=%d bld=%d war=%s score=%d" % [
			p.civ, p.alive, w.cities_of(p.id).size(), pop, w.units_of(p.id).size(), p.techs.size(), p.civics.size(),
			p.gold, p.government, p.religion, dists, blds, p.at_war.keys(), w.score(p.id)])
