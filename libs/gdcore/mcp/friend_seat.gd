class_name FriendSeat
extends Node
## A seat of a direct-play game taken by an outside player, such as an AI
## through MCP (see McpFriend). It joins by a dictators:// link like a human
## (NetSession), keeps the game in memory, checks its commands with Commands
## before it sends them, and ends its turns with a signed package like NetPlay.
##
## Offline form (tests, or a world played on this computer): attach_local()
## plays one player of a world directly; ending the turn runs the computer
## players until this player moves again.

signal turn_started
signal updated        # anything a waiting client may want to look at again

const KEY_DIR: String = "user://mcp"
const CHAT_KEEP: int = 60
const NOTICE_KEEP: int = 30

var data: GameData
var player_name: String = "AI friend"
var state: String = "idle"        # idle | connecting | lobby | playing | over | failed
var error: String = ""
var session: NetSession = null
var game: NetGame = null
var world: World = null
var turn_cmds: Array = []
var lobby: Array = []             # [{ name, online }]
var chat_log: Array[Dictionary] = []   # { n, seat, name, text, turn }
var notices: Array[Dictionary] = []    # { n, text }
var chat_seen: int = 0            # last chat n a client was shown
var notice_seen: int = 0

var _local_pid: int = -1
var _n: int = 0


# ---------------------------------------------------------------- joining

## Joins the game of a dictators://join/... or dictators://lan/... link.
## Returns "" or an error key.
func join(link_text: String, who: String = "") -> String:
	var l: Dictionary = NetLinks.parse(link_text)
	if l.is_empty():
		return "bad_link"
	if state in ["connecting", "lobby", "playing"]:
		return "already_joined"
	if not who.strip_edges().is_empty():
		player_name = who.strip_edges().left(24)
	leave()
	session = NetSession.new()
	session.name = "FriendSession"
	session.my_name = player_name
	session.key = _load_key(player_name)
	add_child(session)
	session.joined_lobby.connect(func() -> void:
		state = "lobby"
		updated.emit())
	session.lobby_changed.connect(func(seats: Array) -> void:
		lobby = seats.duplicate(true)
		if state == "connecting":
			state = "lobby"
		updated.emit())
	session.package_received.connect(_on_package)
	session.command_received.connect(_on_remote_command)
	session.chat_received.connect(func(seat: int, text: String) -> void: _add_chat(seat, text))
	session.presence_changed.connect(func(online: Array) -> void:
		for i: int in mini(online.size(), lobby.size()):
			(lobby[i] as Dictionary)["online"] = online[i]
		updated.emit())
	session.failed.connect(_on_failed)
	state = "connecting"
	error = ""
	if str(l["kind"]) == "online":
		session.join_online(str(l["server"]), str(l["room"]))
	else:
		session.join_lan(str(l["host"]), int(l["port"]))
	updated.emit()
	return ""


func leave() -> void:
	if session != null and is_instance_valid(session):
		session.close()
		session.queue_free()
	session = null
	game = null
	world = null
	lobby = []
	turn_cmds.clear()
	state = "idle"


## Plays player `pid` of a world on this computer (no network).
func attach_local(w: World, pid: int) -> void:
	leave()
	world = w
	_local_pid = pid
	if world.ai == null:
		world.ai = AIPlayer.new()
	state = "over" if world.game_over else "playing"


## The key this name signs its turns with, kept between runs so the host lets
## the same player back into a running game after a restart.
func _load_key(who: String) -> CryptoKey:
	DirAccess.make_dir_recursive_absolute(KEY_DIR)
	var safe: String = who.validate_filename().replace(" ", "_").to_lower()
	var path: String = KEY_DIR.path_join("%s.key" % (safe if not safe.is_empty() else "friend"))
	var k := CryptoKey.new()
	if FileAccess.file_exists(path) and k.load(path) == OK:
		return k
	k = TurnPackage.new_key()
	k.save(path)
	return k


func _on_failed(reason: String) -> void:
	error = reason
	if game == null or reason in ["lost", "closed"]:
		state = "failed"
	notice("Connection: " + reason)
	updated.emit()


# ---------------------------------------------------------------- turns

func my_pid() -> int:
	if _local_pid >= 0:
		return _local_pid
	return game.my_pid() if game != null else -1


func is_my_turn() -> bool:
	if world == null or world.game_over:
		return false
	if _local_pid >= 0:
		return world.current == _local_pid
	return game != null and game.is_my_turn()


func _on_package(bytes: PackedByteArray, _peer: int) -> void:
	if game == null:
		var g: NetGame = NetGame.from_package(bytes)
		if g == null:
			notice("A damaged turn arrived.")
			return
		g.key = session.key
		var mine: String = session.pub_key()
		g.my_seat = g.seats.find_custom(func(st: Dictionary) -> bool: return str(st["key"]) == mine)
		if g.my_seat < 0:
			error = "started"
			state = "failed"
			updated.emit()
			return
		game = g
		session.game = g
		_adopt()
		notice("The game has started: you play %s (player %d)." % [world.civ_name(my_pid()), my_pid()])
		return
	else:
		if NetGame.game_id_of(bytes) != game.id:
			return
		var r: Dictionary = game.accept(bytes, data)
		if not bool(r["ok"]):
			if str(r["error"]) != "duplicate":
				notice("A turn was rejected: %s." % str(r["error"]))
			return
		if str(r["verified"]) == "mismatch":
			notice("The turn of %s replayed differently here; their result is used." % game.seat_name(int(r["from"])))
	_adopt()


## Makes the last accepted package the world.
func _adopt() -> void:
	world = game.world(data)
	world.ai = AIPlayer.new()
	turn_cmds.clear()
	var mine: bool = game.is_my_turn()
	world.command_lock = not mine
	world.command_sink = _on_local_command if mine else Callable()
	state = "over" if world.game_over else "playing"
	if mine:
		notice("Your turn %d has started." % world.turn)
		turn_started.emit()
	updated.emit()


func _on_local_command(c: Dictionary) -> void:
	turn_cmds.append(c)
	if session != null:
		session.send_command(c)


## Live: another player's command as it happens (the turn package that follows
## is what counts).
func _on_remote_command(_seat: int, c: Dictionary) -> void:
	if world == null or is_my_turn() or world.game_over:
		return
	if Commands.check(world, c, world.current).is_empty():
		Commands.apply(world, c)


## Runs a game command for this player. Returns { ok, result } or { error }.
func run_command(op: String, args: Array) -> Dictionary:
	if world == null:
		return {"error": "no_game"}
	if not is_my_turn():
		return {"error": "not_your_turn"}
	var c: Dictionary = Commands.make(op, args)
	var why: String = Commands.check(world, c, my_pid())
	if not why.is_empty():
		return {"error": why}
	var r: Variant = world.cmd.run(op, Commands.decode_args(c) as Array)
	return {"ok": true, "result": r}


## Ends this player's turn. Returns "" or an error key.
func end_turn() -> String:
	if not is_my_turn():
		return "not_your_turn"
	world.command_sink = Callable()
	if _local_pid >= 0:
		world.end_turn()
		state = "over" if world.game_over else "playing"
		if is_my_turn():
			turn_started.emit()
		updated.emit()
		return ""
	world.end_turn()
	var bytes: PackedByteArray = game.make_turn(world, turn_cmds)
	session.send_package(bytes)
	_adopt()
	return ""


# ---------------------------------------------------------------- chat and notices

func send_chat(text: String) -> String:
	var t: String = text.strip_edges().left(300)
	if t.is_empty():
		return "empty"
	if session == null:
		# Offline there is nobody to read it; keep it in the log.
		_add_chat(maxi(0, my_pid()), t)
		return ""
	if game == null and state != "lobby":
		return "not_connected"
	session.send_chat(t)
	return ""


func _add_chat(seat: int, text: String) -> void:
	_n += 1
	var who: String = ""
	if game != null:
		who = game.seat_name(seat)
	elif seat >= 0 and seat < lobby.size():
		who = str((lobby[seat] as Dictionary).get("name", ""))
	chat_log.append({"n": _n, "seat": seat, "name": who, "text": text, "turn": world.turn if world != null else 0,
		"mine": game != null and seat == game.my_seat})
	if chat_log.size() > CHAT_KEEP:
		chat_log.remove_at(0)
	updated.emit()


func notice(text: String) -> void:
	_n += 1
	notices.append({"n": _n, "text": text})
	if notices.size() > NOTICE_KEEP:
		notices.remove_at(0)


## Chat lines and notices a client has not been shown yet (marks them shown).
func take_news() -> Dictionary:
	var chat: Array = []
	for c: Dictionary in chat_log:
		if int(c["n"]) > chat_seen and not bool(c.get("mine", false)):
			chat.append({"from": c["name"], "text": c["text"]})
	var notes: Array = []
	for n: Dictionary in notices:
		if int(n["n"]) > notice_seen:
			notes.append(n["text"])
	chat_seen = _n
	notice_seen = _n
	return {"chat": chat, "notices": notes}


func has_news() -> bool:
	for c: Dictionary in chat_log:
		if int(c["n"]) > chat_seen and not bool(c.get("mine", false)):
			return true
	return false
