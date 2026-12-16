extends TestCase
## Network games: commands, signed turn packages and their replay.

const TURNS: int = 6


## Two humans (seats 0 and 1) and two computer players on a small generated map.
func _net_world() -> World:
	var d: GameData = TestHelpers.data()
	var m: HexMap = MapGenerator.generate(d, {}, 11, 40, 28)
	var w := World.new()
	var civs: Array[String] = ["romans", "greeks", "egyptians", "chinese"]
	var humans: Array[bool] = [true, true, false, false]
	w.setup(d, m, civs, humans, 1234)
	w.ai = AIPlayer.new()
	w.start_game()
	return w


func _seats() -> Array:
	return [{"name": "Ann", "email": "ann@example.com"}, {"name": "Bob", "email": "bob@example.com"}]


## Plays the current human's turn with simple orders, through world.cmd.
func _play(w: World) -> Array:
	var cmds: Array = []
	w.command_sink = func(c: Dictionary) -> void: cmds.append(c)
	var pid: int = w.current
	for u: Unit in w.units_of(pid):
		if not w.units.has(u.id):
			continue
		if w.can_found_city(u):
			w.cmd.found_city(u.id)
			continue
		for n: Vector2i in w.map.neighbors(u.cell):
			if w.cmd.move_unit(u.id, n) == "moved":
				break
	for c: City in w.cities_of(pid):
		if c.production.is_empty():
			var opts: Array[Dictionary] = w.production_options(c)
			if not opts.is_empty():
				w.cmd.set_production(c.id, str(opts[0]["kind"]), str(opts[0]["id"]))
	if w.player(pid).research.is_empty() and not w.available_techs(pid).is_empty():
		w.cmd.set_research(pid, w.available_techs(pid)[0])
	w.command_sink = Callable()
	w.end_turn()
	return cmds


func test_commands_round_trip_through_json() -> void:
	var c: Dictionary = Commands.make("set_production", [3, "unit", "warriors", Vector2i(4, 5)])
	var back: Dictionary = JSON.parse_string(JSON.stringify(c))
	var args: Variant = Commands.decode_args(back)
	check(args is Array, "decodes")
	check_eq((args as Array)[0], 3, "city id is an int again")
	check_eq((args as Array)[3], Vector2i(4, 5), "cell")
	check(Commands.decode_args({"op": "rm_rf", "args": []}) == null, "unknown op")
	check(Commands.decode_args({"op": "move_unit", "args": [1]}) == null, "missing argument")
	check(Commands.decode_args({"op": "found_city", "args": [1]}) != null, "optional argument")


func test_commands_check_owner_and_turn() -> void:
	var w: World = _net_world()
	var mine: Unit = w.units_of(0)[0]
	var theirs: Unit = w.units_of(1)[0]
	check_eq(Commands.check(w, Commands.make("fortify", [mine.id]), 0), "", "own unit on own turn")
	check_eq(Commands.check(w, Commands.make("fortify", [theirs.id]), 0), "not_your_unit", "another player's unit")
	check_eq(Commands.check(w, Commands.make("fortify", [theirs.id]), 1), "not_your_turn", "not their turn")
	check_eq(Commands.check(w, Commands.make("set_research", [1, "alphabet"]), 0), "not_you", "research for someone else")


func test_world_cmd_records_and_applies() -> void:
	var w: World = _net_world()
	var got: Array = []
	w.command_sink = func(c: Dictionary) -> void: got.append(c)
	var u: Unit = w.units_of(0)[0]
	w.cmd.fortify(u.id)
	check_eq(got.size(), 1, "recorded")
	check_eq(str(got[0]["op"]), "fortify", "op")
	check_eq(u.activity, "fortify", "applied")


func test_package_sign_open_and_tamper() -> void:
	var w: World = _net_world()
	var g: NetGame = NetGame.create("Test", "email", _seats(), 0)
	var bytes: PackedByteArray = g.make_start(w)
	var pkg: Dictionary = TurnPackage.open(bytes)
	check(not pkg.is_empty(), "opens")
	check(TurnPackage.verify(pkg, str(g.seats[0]["key"])), "signature checks")
	var other := TurnPackage.new_key()
	check(not TurnPackage.verify(pkg, TurnPackage.public_pem(other)), "another key does not")
	var text: String = TurnPackage.armor(bytes, "Test, turn 1")
	var quoted: String = "Hi!\n\n" + text.replace("\n", "\n> ")
	check_eq(TurnPackage.dearmor(quoted), bytes, "survives mail quoting")
	# A changed body no longer matches its signature.
	var body: Dictionary = pkg["body"]
	body["turn"] = 99
	var forged: Dictionary = {"body_text": Commands.canonical_json(body), "sig": pkg["sig"]}
	check(not TurnPackage.verify(forged, str(g.seats[0]["key"])), "tampered body fails")


func test_email_game_turns_replay_identically() -> void:
	var d: GameData = TestHelpers.data()
	var host: NetGame = NetGame.create("Duel", "email", _seats(), 0)
	var start: PackedByteArray = host.make_start(_net_world())
	var guest: NetGame = NetGame.from_package(start)
	check(guest != null, "the invitation opens")
	guest.my_seat = 1
	guest.ensure_key()
	check(host.is_my_turn(), "the host moves first")
	check(not guest.is_my_turn(), "the guest waits")
	var games: Array[NetGame] = [host, guest]
	for i: int in TURNS:
		var mover: NetGame = host if host.is_my_turn() else guest
		var waiter: NetGame = guest if mover == host else host
		check(mover.is_my_turn(), "someone moves (%d)" % i)
		var w: World = mover.world(d)
		w.ai = AIPlayer.new()
		var cmds: Array = _play(w)
		check(not cmds.is_empty(), "orders were given (%d)" % i)
		var bytes: PackedByteArray = mover.make_turn(w, cmds)
		var r: Dictionary = waiter.accept(bytes, d)
		check(bool(r["ok"]), "accepted (%d): %s" % [i, r["error"]])
		check_eq(str(r["verified"]), "replayed", "replay gives the same world (%d)" % i)
		check_eq(waiter.last_hash, mover.last_hash, "same chain (%d)" % i)
		# The same package again is a duplicate; an older one is refused.
		check_eq(str(waiter.accept(bytes, d)["error"]), "duplicate", "duplicate (%d)" % i)
	check(games[0].seq() == TURNS and games[1].seq() == TURNS, "all turns")


func test_turn_out_of_order_and_forged_key_are_refused() -> void:
	var d: GameData = TestHelpers.data()
	var host: NetGame = NetGame.create("Duel", "email", _seats(), 0)
	var start: PackedByteArray = host.make_start(_net_world())
	var guest: NetGame = NetGame.from_package(start)
	guest.my_seat = 1
	guest.ensure_key()
	# The guest cannot move in the host's turn.
	var w: World = guest.world(d)
	w.ai = AIPlayer.new()
	w.end_turn()
	var early: PackedByteArray = guest.make_turn(w, [])
	var h2: NetGame = NetGame.from_package(start)
	h2.my_seat = 0
	check_eq(str(h2.accept(early, d)["error"]), "not_their_turn", "out of turn")
	# Someone else signing as the host is refused once the host's key is known.
	var thief: NetGame = NetGame.from_package(start)
	thief.my_seat = 0
	thief.key = TurnPackage.new_key()
	var w2: World = thief.world(d)
	w2.ai = AIPlayer.new()
	w2.end_turn()
	var forged: PackedByteArray = thief.make_turn(w2, [])
	check_eq(str(guest.accept(forged, d)["error"]), "bad_key", "a stranger's key")


func test_skip_needs_the_deadline() -> void:
	var d: GameData = TestHelpers.data()
	var host: NetGame = NetGame.create("Blitz", "email", _seats(), 3600)
	host.make_start(_net_world())
	check(host.time_left() > 3500, "an hour to move")
	var guest: NetGame = NetGame.from_package(host.last_bytes)
	guest.my_seat = 1
	guest.ensure_key()
	var w: World = guest.world(d)
	w.ai = AIPlayer.new()
	w.end_turn()
	var skip: PackedByteArray = guest.make_skip(w)
	var h2: NetGame = NetGame.from_package(host.last_bytes)
	check_eq(str(h2.accept(skip, d)["error"]), "too_early", "the host still has time")
	check(not h2.overdue(), "not overdue")
	check(h2.overdue(int(Time.get_unix_time_from_system()) + 4000), "overdue later")


func test_links_parse() -> void:
	var l: Dictionary = NetLinks.parse("dictators://join/ABC123?srv=wss%3A%2F%2Fsig.example.com")
	check_eq(str(l.get("kind", "")), "online", "online link")
	check_eq(str(l.get("room", "")), "ABC123", "room")
	check_eq(str(l.get("server", "")), "wss://sig.example.com", "server")
	var lan: Dictionary = NetLinks.parse("dictators://lan/192.168.1.5:7777")
	check_eq(str(lan.get("kind", "")), "lan", "lan link")
	check_eq(str(lan.get("host", "")), "192.168.1.5", "host")
	check_eq(int(lan.get("port", 0)), 7777, "port")
	check_eq(NetLinks.parse(NetLinks.online("XY7Q2K", "wss://a.b/c")).get("room", ""), "XY7Q2K", "round trip")
	check(NetLinks.parse("http://evil").is_empty(), "other links")
	check_eq(NetLinks.parse_emails("a@b.cd, bad, c@d.ef ;e@f.gh"), PackedStringArray(["a@b.cd", "c@d.ef", "e@f.gh"]), "emails")
