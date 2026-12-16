class_name NetSmoke
extends Node
## Developer tour of network games, started with `-- --smoke-net=<dir>`: an
## email game between two players on this computer (the second one is played
## in memory) and a direct-play lobby over the local signaling server.
## Saves screenshots to <dir> and prints what it checked.

var app: Node
var out_dir: String = ""
var _fails: PackedStringArray = []


func run() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	Prefs.player_name = "Ann"
	await _frames(10)
	var mp: MultiplayerScreen = app.call("show_multiplayer", "")
	await _frames(8)
	await _shot("mp_01_menu")
	mp._new_email_game()
	await _frames(4)
	var modal: Node = mp.get_node("Modal")
	var edit: TextEdit = modal.find_children("*", "TextEdit", true, false)[0] as TextEdit
	edit.text = "ann@example.com, bob@example.com, carol@example.com"
	edit.text_changed.emit()
	await _frames(4)
	await _shot("mp_02_email_new")

	# Ann hosts an email game with Bob (2 seats, 2 computer rivals, 1 day per turn).
	var net_setup: Dictionary = {"mode": "email", "name": "Smoke duel", "me": 0, "limit": 86400,
		"seats": [{"name": "Ann", "email": "ann@example.com"}, {"name": "Bob", "email": "bob@example.com"}]}
	MultiplayerScreen.create_game(app, net_setup, {"map": "generator:continents", "size": Vector2i(60, 40), "seed": 11, "civ": "romans", "rivals": 2}, null)
	await _frames(60)
	var net: NetPlay = app.get("net")
	var start: PackedByteArray = net.game.last_bytes
	_check(net.game.is_my_turn(), "Ann moves first")
	await _shot("mp_03_invite_send")
	var game: GameScreen = app.get("_screen") as GameScreen
	game.close_dialogs()
	for u: Unit in game.world.units_of(game.human):
		if game.world.can_found_city(u):
			game.select_unit(u.id)
			game._act("found")
			break
	game.close_dialogs()
	_check(net.turn_cmds.size() > 0, "Ann's orders are recorded (%d)" % net.turn_cmds.size())
	await game._end_turn()
	await _frames(10)
	_check(not net.game.is_my_turn(), "after her turn Ann waits")
	_check(game.world.command_lock, "the map is locked while Bob moves")
	await _shot("mp_04_turn_sent")
	game.close_dialogs()
	await _frames(4)
	await _shot("mp_05_waiting")

	# Bob, on "his computer": opens the invitation and Ann's turn, plays, sends back.
	var bob: NetGame = NetGame.from_package(start)
	bob.my_seat = 1
	bob.ensure_key()
	var r: Dictionary = bob.accept(net.game.last_bytes, Data.data)
	_check(bool(r["ok"]) and str(r["verified"]) == "replayed", "Bob replays Ann's turn: %s" % str(r))
	var w: World = bob.world(Data.data)
	w.ai = AIPlayer.new()
	var cmds: Array = []
	w.command_sink = func(c: Dictionary) -> void: cmds.append(c)
	for u2: Unit in w.units_of(w.current):
		if w.can_found_city(u2):
			w.cmd.found_city(u2.id)
			break
	w.command_sink = Callable()
	w.end_turn()
	var back: PackedByteArray = bob.make_turn(w, cmds)
	var err: String = net.receive(back)
	await _frames(10)
	_check(err.is_empty(), "Ann accepts Bob's turn (%s)" % err)
	_check(net.game.is_my_turn() and not game.world.command_lock, "Ann's turn again")
	await _shot("mp_06_your_turn_again")

	# Direct play: a lobby over the local signaling server with a second player.
	var server := SignalingServer.new()
	app.add_child(server)
	server.start(0, "127.0.0.1")
	Prefs.signaling_url = "ws://127.0.0.1:%d" % server.port
	mp = app.call("show_multiplayer", "")
	await _frames(6)
	if NetLink.webrtc_available():
		mp._host("online")
	else:
		mp._host("lan")
	await _frames(4)
	var open_btn: Button = null
	for b: Node in mp.get_node("Modal").find_children("*", "Button", true, false):
		if (b as Button).text == Data.t("mp_open_room"):
			open_btn = b as Button
	open_btn.pressed.emit()
	var t0: int = Time.get_ticks_msec()
	while mp._session != null and mp._session.lobby.is_empty() and Time.get_ticks_msec() - t0 < 10000:
		await _frames(1)
	var room: String = mp._session.link.room
	var guest := NetSession.new()
	guest.my_name = "Bob"
	guest.key = TurnPackage.new_key()
	add_child(guest)
	if NetLink.webrtc_available():
		guest.join_online(Prefs.signaling_url, room)
	else:
		guest.join_lan("127.0.0.1", Prefs.lan_port)
	t0 = Time.get_ticks_msec()
	while mp._session.lobby.size() < 2 and Time.get_ticks_msec() - t0 < 15000:
		await _frames(1)
	_check(mp._session.lobby.size() == 2, "Bob is in the lobby (%s)" % ("WebRTC" if NetLink.webrtc_available() else "LAN"))
	await _frames(4)
	await _shot("mp_07_lobby")
	var host_session: NetSession = mp._session
	var setup_net: Dictionary = {"mode": "online", "name": host_session.game_name, "seats": [], "me": 0, "limit": 300}
	mp._handoff()
	MultiplayerScreen.create_game(app, setup_net, {"map": "generator:continents", "size": Vector2i(60, 40), "seed": 5, "civ": "greeks", "rivals": 1}, host_session)
	var got_start: Array = []
	guest.package_received.connect(func(b2: PackedByteArray, _p: int) -> void: got_start.append(b2))
	t0 = Time.get_ticks_msec()
	while got_start.is_empty() and Time.get_ticks_msec() - t0 < 10000:
		await _frames(1)
	_check(not got_start.is_empty(), "Bob gets the first turn package")
	await _frames(60)
	await _shot("mp_08_live_game")
	guest.close()
	app.call("show_main_menu")
	server.stop()
	await _frames(10)
	print("NET SMOKE: %s" % ("OK" if _fails.is_empty() else "FAIL"))
	for f: String in _fails:
		print("  FAIL ", f)
	get_tree().quit(0 if _fails.is_empty() else 1)


func _check(cond: bool, what: String) -> void:
	print(("  ok   " if cond else "  FAIL ") + what)
	if not cond:
		_fails.append(what)


func _frames(n: int) -> void:
	for i: int in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name + ".png"))
