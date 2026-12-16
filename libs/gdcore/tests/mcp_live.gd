extends SceneTree
## Live check of the AI friend's MCP seat: a host (NetSession over ENet) and an
## McpFriend in one process. The friend joins through the join_game tool, the
## host starts the game and moves, the friend plays its turn through the tools
## (over HTTP for one call, the rest straight into the server), the host accepts
## the friend's turn by replaying it, and a chat line goes both ways.
##   godot --headless --path apps/desktop -s res://addons/gdcore/tests/mcp_live.gd

const PORT: int = 17781

var _data: GameData
var _host: NetSession
var _host_game: NetGame
var _friend: McpFriend
var _steps: PackedStringArray = []
var _fail: String = ""
var _host_got_turn: String = ""
var _host_chat: String = ""
var _id: int = 0


func _initialize() -> void:
	_data = GameData.from_file("res://assets/build/data.json")
	_run()


func _run() -> void:
	await process_frame
	_host = NetSession.new()
	_host.my_name = "Ann"
	_host.key = TurnPackage.new_key()
	root.add_child(_host)
	_host.failed.connect(func(r: String) -> void: _done("host failed: " + r))
	_host.package_received.connect(_host_package)
	_host.chat_received.connect(func(seat: int, text: String) -> void:
		if seat == 1:
			_host_chat = text)
	_host.host_lan(PORT)

	_friend = McpFriend.new()
	_friend.data = _data
	_friend.stdio = false
	_friend.http_port = 0
	_friend.player_name = "Claude"
	root.add_child(_friend)
	await process_frame

	var init: Dictionary = await _rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "live", "version": "1"}})
	_expect(str((init.get("result", {}) as Dictionary).get("protocolVersion", "")) == "2025-06-18", "initialize")
	var listed: Dictionary = await _rpc("tools/list", {})
	_expect(((listed["result"] as Dictionary)["tools"] as Array).size() >= 12, "tools/list")
	var joined: Variant = await _tool("join_game", {"link": NetLinks.lan("127.0.0.1", PORT), "name": "Claude"})
	_expect(joined is Dictionary and bool((joined as Dictionary).get("ok", false)), "join_game")

	# The lobby: the host starts once the friend is in.
	var t0: int = Time.get_ticks_msec()
	while _host.lobby.size() < 2 and Time.get_ticks_msec() - t0 < 10000:
		await process_frame
	_expect(_host.lobby.size() == 2 and str(_host.lobby[1]["name"]) == "Claude", "friend in the host's lobby")
	if not _fail.is_empty():
		return _done("")
	_start_game()

	# The friend waits for its turn (over HTTP: the request stays open).
	var st: Variant = await _http_tool("wait_for_turn", {"timeout_seconds": 20})
	_expect(st is Dictionary and bool((st as Dictionary).get("your_turn", false)), "wait_for_turn over HTTP: %s" % str(st))
	if not _fail.is_empty():
		return _done("")
	var ov: Dictionary = await _tool("get_overview", {})
	_expect((ov.get("units", []) as Array).size() > 0, "overview lists units")
	var pid: int = int(ov["player_id"])
	_expect(pid == 1, "friend plays player 1")
	var unit_id: int = int(((ov["units"] as Array)[0] as Dictionary)["id"])
	var cell: Array = ((ov["units"] as Array)[0] as Dictionary)["cell"]
	var mv: Dictionary = await _tool("get_map", {"x": cell[0], "y": cell[1], "radius": 2})
	_expect((mv.get("tiles", []) as Array).size() > 0, "map around the unit")
	# Settlers found a city; the city then gets production.
	var founded := false
	for u: Variant in ov["units"]:
		var ud: Dictionary = await _tool("get_unit", {"unit_id": (u as Dictionary)["id"]})
		if (ud.get("can", []) as Array).has("found_city"):
			var r: Dictionary = await _tool("command", {"op": "found_city", "args": [ud["id"]]})
			founded = bool(r.get("ok", false)) and r.get("result") is Dictionary
			break
	_expect(founded, "found a city through `command`")
	var ov2: Dictionary = await _tool("get_overview", {})
	if not (ov2["cities"] as Array).is_empty():
		var cid: int = int(((ov2["cities"] as Array)[0] as Dictionary)["id"])
		var cv: Dictionary = await _tool("get_city", {"city_id": cid})
		var opts: Array = cv.get("can_build", []) as Array
		_expect(not opts.is_empty(), "city can build something")
		var pick: Dictionary = opts[0]
		var sp: Dictionary = await _tool("command", {"op": "set_production", "args": [cid, pick["kind"], pick["id"]]})
		_expect(bool(sp.get("ok", false)), "set production")
	var rv: Dictionary = await _tool("get_research", {})
	var techs: Array = rv.get("techs_available", []) as Array
	if not techs.is_empty():
		var sr: Dictionary = await _tool("command", {"op": "set_research", "args": [pid, (techs[0] as Dictionary)["id"]]})
		_expect(bool(sr.get("ok", false)) and sr.get("result") == true, "set research")
	var bad: Variant = await _tool("command", {"op": "fortify", "args": [99999]})
	_expect(bad is Dictionary and str((bad as Dictionary).get("error", "")) == "not_your_unit", "foreign unit refused")
	await _tool("get_diplomacy", {})
	var lk: Dictionary = await _tool("lookup", {"type": "units", "id": "warriors"})
	_expect(int(lk.get("attack", -1)) == 1, "lookup")
	await _tool("send_chat", {"text": "Hello, Ann!"})
	_host.send_chat("Hi Claude")
	var et: Dictionary = await _tool("end_turn", {})
	_expect(not bool(et.get("your_turn", true)), "end_turn hands the turn back")

	t0 = Time.get_ticks_msec()
	while (_host_got_turn.is_empty() or _host_chat.is_empty()) and Time.get_ticks_msec() - t0 < 10000:
		await process_frame
	_expect(_host_got_turn == "replayed", "host replayed the friend's turn: %s" % _host_got_turn)
	_expect(_host_chat == "Hello, Ann!", "host got the friend's chat")
	var st2: Dictionary = await _tool("get_status", {})
	var chat: Array = st2.get("chat", []) as Array
	_expect(chat.size() == 1 and str((chat[0] as Dictionary)["text"]) == "Hi Claude", "friend got the host's chat: %s" % str(st2))
	_done("")


func _start_game() -> void:
	var m: HexMap = MapGenerator.generate(_data, {}, 5, 40, 28)
	var w := World.new()
	var civs: Array[String] = ["romans", "greeks", "egyptians"]
	var humans: Array[bool] = [true, true, false]
	w.setup(_data, m, civs, humans, 99)
	w.ai = AIPlayer.new()
	w.start_game()
	_host_game = NetGame.create("Live MCP", "lan", _host.seats_for_game(), 0, 0)
	_host_game.key = _host.key
	_host_game.ensure_key()
	_host.start(_host_game, _host_game.make_start(w))
	# Ann's turn: one command, then the turn goes to the friend.
	var hw: World = _host_game.world(_data)
	hw.ai = AIPlayer.new()
	var c: Dictionary = Commands.make("fortify", [hw.units_of(0)[0].id])
	Commands.apply(hw, c)
	_host.send_command(c)
	hw.end_turn()
	_host.send_package(_host_game.make_turn(hw, [c]))
	_steps.append("host started and moved")


func _host_package(bytes: PackedByteArray, from_peer: int) -> void:
	var r: Dictionary = _host_game.accept(bytes, _data)
	_host_got_turn = str(r["verified"]) if bool(r["ok"]) else "rejected: " + str(r["error"])
	if bool(r["ok"]):
		_host.share_package(bytes, from_peer)


func _rpc(method: String, params: Dictionary) -> Dictionary:
	_id += 1
	var box: Array = [null]
	_friend.server.handle({"jsonrpc": "2.0", "id": _id, "method": method, "params": params}, func(r: Variant) -> void: box[0] = r)
	while box[0] == null:
		await process_frame
	return box[0] as Dictionary


## Calls a tool and returns its parsed JSON answer.
func _tool(tool_name: String, args: Dictionary) -> Variant:
	var r: Dictionary = await _rpc("tools/call", {"name": tool_name, "arguments": args})
	var text: String = str((((r["result"] as Dictionary)["content"] as Array)[0] as Dictionary)["text"])
	_steps.append("%s -> %s" % [tool_name, text.left(160)])
	return JSON.parse_string(text)


## The same over the HTTP transport.
func _http_tool(tool_name: String, args: Dictionary) -> Variant:
	var h := HTTPClient.new()
	h.connect_to_host("127.0.0.1", _friend.http.port)
	var t0: int = Time.get_ticks_msec()
	while h.get_status() in [HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING] and Time.get_ticks_msec() - t0 < 5000:
		h.poll()
		await process_frame
	_id += 1
	var body: String = JSON.stringify({"jsonrpc": "2.0", "id": _id, "method": "tools/call", "params": {"name": tool_name, "arguments": args}})
	h.request(HTTPClient.METHOD_POST, "/mcp", ["Content-Type: application/json", "Accept: application/json, text/event-stream"], body)
	var out := PackedByteArray()
	while Time.get_ticks_msec() - t0 < 30000:
		h.poll()
		if h.get_status() == HTTPClient.STATUS_BODY:
			out.append_array(h.read_response_body_chunk())
			if h.get_response_body_length() >= 0 and out.size() >= h.get_response_body_length():
				break
		await process_frame
	var r: Variant = JSON.parse_string(out.get_string_from_utf8()) if not out.is_empty() else null
	if not r is Dictionary:
		_steps.append("http status %d, code %d, body %s" % [h.get_status(), h.get_response_code(), out.get_string_from_utf8().left(200)])
		return null
	var text: String = str(((((r as Dictionary)["result"] as Dictionary)["content"] as Array)[0] as Dictionary)["text"])
	_steps.append("http %s -> %s" % [tool_name, text.left(160)])
	return JSON.parse_string(text)


func _expect(ok: bool, what: String) -> void:
	_steps.append(("ok   " if ok else "FAIL ") + what)
	if not ok and _fail.is_empty():
		_fail = what


func _done(reason: String) -> void:
	if not reason.is_empty() and _fail.is_empty():
		_fail = reason
	for s: String in _steps:
		print("  ", s)
	print("MCP LIVE: ", "PASS" if _fail.is_empty() else "FAIL: " + _fail)
	quit(0 if _fail.is_empty() else 1)
