extends TestCase
## The AI friend's MCP seat: the protocol and the tools on a world played on
## this computer (the network path is checked live by tests/mcp_live.gd).


func _server() -> McpServer:
	var s := McpServer.new()
	s.add_tool("echo", "Echo", {"x": {"type": "integer"}}, ["x"], func(a: Dictionary) -> Variant: return {"x": a.get("x")})
	s.add_tool("fail", "Fails", {}, [], func(_a: Dictionary) -> Variant: return {"error": "nope"})
	s.add_tool("later", "Async", {}, [], func(_a: Dictionary, done: Callable) -> void: done.call("done later"), true)
	return s


func _call(s: McpServer, msg: Dictionary) -> Variant:
	var box: Array = ["none"]
	s.handle(msg, func(r: Variant) -> void: box[0] = r)
	return box[0]


func _text(r: Variant) -> String:
	return str((((r as Dictionary)["result"] as Dictionary)["content"] as Array)[0]["text"])


func test_protocol_basics() -> void:
	var s: McpServer = _server()
	var init: Dictionary = _call(s, {"jsonrpc": "2.0", "id": 1.0, "method": "initialize", "params": {"protocolVersion": "2025-03-26"}})
	check_eq(init["id"], 1, "a whole float id is answered as an int")
	check_eq((init["result"] as Dictionary)["protocolVersion"], "2025-03-26", "known version is echoed")
	var init2: Dictionary = _call(s, {"jsonrpc": "2.0", "id": 2, "method": "initialize", "params": {"protocolVersion": "1999-01-01"}})
	check_eq((init2["result"] as Dictionary)["protocolVersion"], McpServer.PROTOCOLS[0], "unknown version gets the newest")
	check(_call(s, {"jsonrpc": "2.0", "method": "notifications/initialized"}) == null, "notifications get no answer")
	var list: Dictionary = _call(s, {"jsonrpc": "2.0", "id": 3, "method": "tools/list"})
	check_eq(((list["result"] as Dictionary)["tools"] as Array).size(), 3, "three tools")
	var unknown: Dictionary = _call(s, {"jsonrpc": "2.0", "id": 4, "method": "nope"})
	check_eq(int((unknown["error"] as Dictionary)["code"]), -32601, "method not found")


func test_tool_calls() -> void:
	var s: McpServer = _server()
	var r: Variant = _call(s, {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "echo", "arguments": {"x": 5.0}}})
	check_eq(_text(r), "{\"x\":5}", "whole floats come out as ints")
	var f: Dictionary = _call(s, {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "fail"}})
	check(bool((f["result"] as Dictionary)["isError"]), "an error result is marked")
	check_eq(_text(_call(s, {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "later"}})), "done later", "async tool")
	var miss: Dictionary = _call(s, {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "missing"}})
	check(miss.has("error"), "unknown tool")


func test_text_and_batches() -> void:
	var s: McpServer = _server()
	var out: Array = []
	s.handle_text("{not json", func(t: String) -> void: out.append(t))
	check(out.size() == 1 and str(out[0]).contains("-32700"), "parse error")
	out.clear()
	s.handle_text(JSON.stringify([{"jsonrpc": "2.0", "id": 1, "method": "ping"}, {"jsonrpc": "2.0", "method": "notifications/x"}]), func(t: String) -> void: out.append(t))
	check_eq(out.size(), 1, "one answer for a batch")
	var arr: Variant = JSON.parse_string(str(out[0]))
	check(arr is Array and (arr as Array).size() == 1, "the notification has no entry")


func _local_seat() -> FriendSeat:
	var d: GameData = TestHelpers.data()
	var m: HexMap = MapGenerator.generate(d, {}, 7, 40, 28)
	var w := World.new()
	var civs: Array[String] = ["romans", "greeks"]
	var humans: Array[bool] = [true, false]
	w.setup(d, m, civs, humans, 321)
	w.ai = AIPlayer.new()
	w.start_game()
	var seat := FriendSeat.new()
	seat.data = d
	seat.attach_local(w, 0)
	return seat


func test_tools_on_a_local_world() -> void:
	var seat: FriendSeat = _local_seat()
	var t := FriendTools.new()
	t.seat = seat
	var ov: Dictionary = t.overview()
	check_eq(int(ov["player_id"]), 0, "plays player 0")
	check(bool(ov["your_turn"]), "first turn is ours")
	check(not (ov["units"] as Array).is_empty(), "units listed")
	check(not (ov["needs_orders"] as Array).is_empty(), "units wait for orders")
	var u: Dictionary = (ov["units"] as Array)[0]
	var uv: Dictionary = t.unit_view(int(u["id"]))
	check_eq((uv["neighbors"] as Array).size(), 6, "six neighbors in the middle of the map")
	var mv: Dictionary = t.map_view({"x": (u["cell"] as Array)[0], "y": (u["cell"] as Array)[1], "radius": 1})
	check_eq((mv["tiles"] as Array).size(), 7, "the unit sees its ring")
	check(t.unit_view(99999).has("error"), "unknown unit")
	var bad: Dictionary = t.command("move_unit", [int(u["id"])])
	check(str(bad.get("error", "")).begins_with("bad_command"), "missing argument explained")
	check(t.command("rm_rf", []).has("error"), "unknown op")
	var techs: Array = t.research_view()["techs_available"]
	var res: Dictionary = t.command("set_research", [0, (techs[0] as Dictionary)["id"]])
	check(bool(res.get("ok", false)) and res["result"] == true, "research set")
	check_eq(seat.world.player(0).research, str((techs[0] as Dictionary)["id"]), "in the world")
	check(t.command("fortify", [int(u["id"])]).get("ok", false), "fortify")
	var turn: int = seat.world.turn
	var st: Dictionary = t.end_turn()
	check_eq(int(st["turn"]), turn + 1, "the computer moved and the next turn is ours")
	check(bool(st["your_turn"]), "our turn again")
	check(t.lookup("units", "").has("ids"), "lookup lists ids")
	check_eq(str(t.lookup("units", "settlers")["name"]), "Settlers", "names in English")
	check(t.lookup("nothing", "").has("types"), "unknown type lists the types")
	seat.free()


func test_wait_answers_at_once_on_our_turn() -> void:
	var seat: FriendSeat = _local_seat()
	var t := FriendTools.new()
	t.seat = seat
	var box: Array = [null]
	t._wait({"timeout_seconds": 5}, func(r: Variant) -> void: box[0] = r)
	check(box[0] is Dictionary and bool((box[0] as Dictionary)["your_turn"]), "no waiting when it is our turn")
	seat.free()


func test_partner_rules_come_first() -> void:
	var seat: FriendSeat = _local_seat()
	var t := FriendTools.new()
	t.seat = seat
	var s := McpServer.new()
	t.register(s)
	check_eq(str(s.tools[0]["name"]), "how_to_be_a_good_game_partner", "the rules are the first tool")
	check(s.instructions.contains("how_to_be_a_good_game_partner"), "the instructions point to them")
	var r: Variant = (s.tools[0]["fn"] as Callable).call({})
	check(str(r).contains("Their wish wins"), "the human's own task wins")
	seat.free()
