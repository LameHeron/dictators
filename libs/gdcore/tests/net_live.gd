extends SceneTree
## Live network check: a host and a client in one process connect through the
## local signaling server (WebRTC) or ENet, pass the lobby, the first package, a
## command and a turn. Usage (needs the webrtc extension for "online", see `make webrtc`):
##   godot --headless --path apps/desktop -s res://addons/gdcore/tests/net_live.gd -- online|lan [ws://server]
## With a server address the online check uses it (e.g. `wrangler dev` of tools/signaling).

var _mode: String = "online"
var _server: SignalingServer
var _host: NetSession
var _client: NetSession
var _third: NetSession                 # a third player: gets everything through the host
var _third_pkgs: int = 0
var _third_cmds: int = 0
var _steps: PackedStringArray = []
var _fail: String = ""
var _client_game: NetGame = null
var _host_game: NetGame = null
var _time: float = 0.0
var _url: String = ""


func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() > 0:
		_mode = args[0]
	if args.size() > 1:
		_url = args[1]
	if _mode == "online":
		if not NetLink.webrtc_available():
			print("SKIP: WebRTC is not available (run `make webrtc`)")
			quit(0)
			return
		if _url.is_empty():
			_server = SignalingServer.new()
			root.add_child(_server)
			if _server.start(0, "127.0.0.1") != OK:
				_done("the signaling server did not start")
				return
			_url = "ws://127.0.0.1:%d" % _server.port
	_host = _session("Ann")
	_client = _session("Bob")
	_third = _session("Cid")
	_third.package_received.connect(func(_b: PackedByteArray, _p: int) -> void: _third_pkgs += 1)
	_third.command_received.connect(func(_s: int, _c: Dictionary) -> void: _third_cmds += 1)
	_host.link.hosted.connect(func(room: String) -> void:
		_steps.append("hosted " + room)
		_client.join_online(_url, room)
		_third.join_online(_url, room))
	_host.lobby_changed.connect(func(seats: Array) -> void:
		if seats.size() == 3 and _host_game == null:
			_steps.append("lobby 3")
			_start_game())
	_client.package_received.connect(_client_package)
	_client.command_received.connect(func(seat: int, cmd: Dictionary) -> void:
		_steps.append("client got %s from seat %d" % [cmd["op"], seat]))
	_host.command_received.connect(func(seat: int, cmd: Dictionary) -> void:
		_steps.append("host got %s from seat %d" % [cmd["op"], seat]))
	_host.package_received.connect(_host_package)
	if _mode == "online":
		_host.host_online(_url)
	else:
		_host.host_lan(17777)
		_client.join_lan("127.0.0.1", 17777)
		_third.join_lan("127.0.0.1", 17777)


func _session(who: String) -> NetSession:
	var s := NetSession.new()
	s.my_name = who
	s.key = TurnPackage.new_key()
	s.link.ice_servers = []   # localhost needs no STUN
	root.add_child(s)
	s.failed.connect(func(r: String) -> void: _done("%s failed: %s" % [who, r]))
	return s


func _world() -> World:
	var d: GameData = GameData.from_file("res://assets/build/data.json")
	var m: HexMap = MapGenerator.generate(d, {}, 3, 40, 28)
	var w := World.new()
	var civs: Array[String] = ["romans", "greeks", "zulus", "chinese"]
	var humans: Array[bool] = [true, true, true, false]
	w.setup(d, m, civs, humans, 77)
	w.ai = AIPlayer.new()
	w.start_game()
	return w


func _start_game() -> void:
	_host_game = NetGame.create("Live", _mode, _host.seats_for_game(), 0, 0)
	_host_game.key = _host.key
	var bytes: PackedByteArray = _host_game.make_start(_world())
	_host.start(_host_game, bytes)
	# The host moves: one live command, then the turn.
	var w: World = _host_game.world(GameData.from_file("res://assets/build/data.json"))
	w.ai = AIPlayer.new()
	var u: Unit = w.units_of(0)[0]
	var c: Dictionary = Commands.make("fortify", [u.id])
	Commands.apply(w, c)
	_host.send_command(c)
	w.end_turn()
	_host.send_package(_host_game.make_turn(w, [c]))


func _client_package(bytes: PackedByteArray, _from: int) -> void:
	var d: GameData = GameData.from_file("res://assets/build/data.json")
	if _client_game == null:
		_client_game = NetGame.from_package(bytes)
		_client_game.key = _client.key
		_client_game.my_seat = _client_game.seats.find_custom(func(s: Dictionary) -> bool: return str(s["key"]) == _client.pub_key())
		_client.game = _client_game
		_steps.append("client seat %d" % _client_game.my_seat)
		return
	var r: Dictionary = _client_game.accept(bytes, d)
	_steps.append("client accepted turn: %s %s" % [r["ok"], r["verified"]])
	if not bool(r["ok"]) or str(r["verified"]) != "replayed":
		_done("client could not accept: " + str(r))
		return
	# Bob's turn: a command and the turn back to the host.
	var w: World = _client_game.world(d)
	w.ai = AIPlayer.new()
	var u: Unit = w.units_of(1)[0]
	var c: Dictionary = Commands.make("sentry", [u.id])
	Commands.apply(w, c)
	_client.send_command(c)
	w.end_turn()
	_client.send_package(_client_game.make_turn(w, [c]))


func _host_package(bytes: PackedByteArray, from_peer: int) -> void:
	var r: Dictionary = _host_game.accept(bytes, GameData.from_file("res://assets/build/data.json"))
	_steps.append("host accepted turn: %s %s" % [r["ok"], r["verified"]])
	if bool(r["ok"]):
		_host.share_package(bytes, from_peer)
		# Cid gets the start, Ann's turn and Bob's turn, and both players' commands.
		var t0: float = _time
		while (_third_pkgs < 3 or _third_cmds < 2) and _time - t0 < 10.0:
			await process_frame
		_steps.append("third player got %d packages, %d commands" % [_third_pkgs, _third_cmds])
		_done("" if _third_pkgs >= 3 and _third_cmds >= 2 else "the third player missed messages")
	else:
		_done("host could not accept: " + str(r))


func _process(delta: float) -> bool:
	_time += delta
	if _time > 30.0 and _fail.is_empty():
		_done("timeout")
	return false


func _done(err: String) -> void:
	for s: String in _steps:
		print("  ", s)
	if err.is_empty():
		print("NET LIVE (%s): OK" % _mode)
		quit(0)
	else:
		_fail = err
		print("NET LIVE (%s): FAIL %s" % [_mode, err])
		quit(1)
