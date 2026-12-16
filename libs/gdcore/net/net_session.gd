class_name NetSession
extends Node
## Direct play over a NetLink: the lobby, then turns and live commands.
## The host (peer 1) keeps the lobby, relays commands and turn packages to every
## player and lets a player who lost the connection back in (players are known
## by their key). The game itself (NetGame, the world) belongs to the caller:
## it accepts packages and applies commands.
##
## Messages: hello { name, key, ver } -> lobby { seats: [{ name, online }], name, limit }
##           full | started | pkg { data (base64 envelope) } | cmd { seat, cmd } | cmds { list }
##           presence { online: [bool] } | chat { seat, text }

signal lobby_changed(seats: Array)
signal joined_lobby                         # a client is in the host's lobby
signal package_received(bytes: PackedByteArray, from_peer: int)
signal command_received(seat: int, cmd: Dictionary)
signal presence_changed(online: Array)
signal chat_received(seat: int, text: String)
signal failed(reason: String)               # link failures, full, version

var link: NetLink
var is_host: bool = false
var my_name: String = ""
var key: CryptoKey
var max_seats: int = 8
var game_name: String = ""
var limit: int = 0
var lobby: Array[Dictionary] = []          # host: { name, peer, key, online }
var game: NetGame = null                   # set once the game starts
var turn_cmds: Array = []                  # host: commands of the turn in progress
var online: Array = []                     # seats connected now

var _peer_seat: Dictionary = {}            # peer id -> seat (host)


func _init() -> void:
	link = NetLink.new()
	link.name = "Link"
	add_child(link)
	link.connected.connect(_on_connected)
	link.peer_joined.connect(func(_id: int) -> void: pass)
	link.peer_left.connect(_on_peer_left)
	link.message.connect(_on_message)
	link.failed.connect(func(r: String) -> void: failed.emit(r))


func pub_key() -> String:
	return TurnPackage.public_pem(key)


# ---------------------------------------------------------------- host

func host_online(server_url: String) -> void:
	is_host = true
	link.host_online(server_url)


func host_lan(port: int) -> void:
	is_host = true
	link.host_lan(port)


func join_online(server_url: String, room: String) -> void:
	link.join_online(server_url, room)


func join_lan(host: String, port: int) -> void:
	link.join_lan(host, port)


func _on_connected(my_id: int) -> void:
	if my_id == 1:
		lobby = [{"name": my_name, "peer": 1, "key": pub_key(), "online": true}]
		_peer_seat[1] = 0
		_send_lobby()
	else:
		link.send(1, {"t": "hello", "name": my_name, "key": pub_key(), "ver": NetGame.app_version})


func _on_peer_left(peer: int) -> void:
	if not is_host:
		return
	if _peer_seat.has(peer):
		var seat: int = _peer_seat[peer]
		_peer_seat.erase(peer)
		if game == null:
			lobby.remove_at(seat)
			_reindex()
		else:
			lobby[seat]["online"] = false
		_send_lobby()


func _reindex() -> void:
	_peer_seat.clear()
	for i: int in lobby.size():
		if bool(lobby[i]["online"]):
			_peer_seat[int(lobby[i]["peer"])] = i


func _send_lobby() -> void:
	var seats: Array = []
	online = []
	for s: Dictionary in lobby:
		seats.append({"name": s["name"], "online": s["online"]})
		online.append(s["online"])
	link.send(0, {"t": "lobby", "seats": seats, "name": game_name, "limit": limit})
	lobby_changed.emit(seats)
	presence_changed.emit(online)


## Host: the seats for NetGame.create, in turn order (keys included).
func seats_for_game() -> Array:
	var out: Array = []
	for s: Dictionary in lobby:
		out.append({"name": s["name"], "key": s["key"]})
	return out


## Host: the game started with the given first package.
func start(g: NetGame, bytes: PackedByteArray) -> void:
	game = g
	turn_cmds.clear()
	link.send(0, {"t": "pkg", "data": Marshalls.raw_to_base64(bytes)})


# ---------------------------------------------------------------- in game

## A command of the local player (their turn): to the host, or from the host to all.
func send_command(cmd: Dictionary) -> void:
	if is_host:
		turn_cmds.append(cmd)
		link.send(0, {"t": "cmd", "seat": game.my_seat if game != null else 0, "cmd": cmd})
	else:
		link.send(1, {"t": "cmd", "cmd": cmd})


## A finished turn made here.
func send_package(bytes: PackedByteArray) -> void:
	if is_host:
		share_package(bytes, 0)
	else:
		link.send(1, {"t": "pkg", "data": Marshalls.raw_to_base64(bytes)})


## Host: a package accepted here goes to every other player.
func share_package(bytes: PackedByteArray, except_peer: int) -> void:
	turn_cmds.clear()
	var msg: Dictionary = {"t": "pkg", "data": Marshalls.raw_to_base64(bytes)}
	for peer: int in _peer_seat:
		if peer != 1 and peer != except_peer:
			link.send(peer, msg)


func send_chat(text: String) -> void:
	var seat: int = game.my_seat if game != null else 0
	if is_host:
		link.send(0, {"t": "chat", "seat": seat, "text": text})
	else:
		link.send(1, {"t": "chat", "text": text})


func close() -> void:
	link.close()


func _on_message(from: int, m: Dictionary) -> void:
	var t: String = str(m.get("t", ""))
	if is_host:
		_host_message(from, t, m)
	else:
		_client_message(t, m)


func _host_message(from: int, t: String, m: Dictionary) -> void:
	match t:
		"hello":
			var k: String = str(m.get("key", ""))
			var who: String = str(m.get("name", "")).strip_edges().left(24)
			if game == null:
				if lobby.size() >= max_seats:
					link.send(from, {"t": "full"})
					return
				lobby.append({"name": who if not who.is_empty() else "Player %d" % (lobby.size() + 1), "peer": from, "key": k, "online": true})
				_peer_seat[from] = lobby.size() - 1
				_send_lobby()
				return
			# A player of a running game comes back: known by their key.
			for i: int in lobby.size():
				if str(lobby[i]["key"]) == k:
					lobby[i]["peer"] = from
					lobby[i]["online"] = true
					_peer_seat[from] = i
					link.send(from, {"t": "pkg", "data": Marshalls.raw_to_base64(game.last_bytes)})
					if not turn_cmds.is_empty():
						link.send(from, {"t": "cmds", "list": turn_cmds})
					_send_lobby()
					return
			link.send(from, {"t": "started"})
		"cmd":
			if game == null or not _peer_seat.has(from):
				return
			var seat: int = _peer_seat[from]
			if seat != game.current_seat():
				return
			var c: Dictionary = m.get("cmd", {}) as Dictionary
			turn_cmds.append(c)
			for peer: int in _peer_seat:
				if peer != 1 and peer != from:
					link.send(peer, {"t": "cmd", "seat": seat, "cmd": c})
			command_received.emit(seat, c)
		"pkg":
			if _peer_seat.has(from):
				package_received.emit(Marshalls.base64_to_raw(str(m.get("data", ""))), from)
		"chat":
			if _peer_seat.has(from):
				var seat2: int = _peer_seat[from]
				var text: String = str(m.get("text", "")).left(300)
				link.send(0, {"t": "chat", "seat": seat2, "text": text})
				chat_received.emit(seat2, text)


func _client_message(t: String, m: Dictionary) -> void:
	match t:
		"lobby":
			game_name = str(m.get("name", ""))
			limit = int(m.get("limit", 0))
			var seats: Array = m.get("seats", []) as Array
			online = []
			for s: Variant in seats:
				online.append(bool((s as Dictionary).get("online", false)))
			if lobby.is_empty():
				joined_lobby.emit()
			lobby = []
			for s2: Variant in seats:
				lobby.append(s2 as Dictionary)
			lobby_changed.emit(seats)
			presence_changed.emit(online)
		"full":
			failed.emit("room_full")
		"started":
			failed.emit("started")
		"pkg":
			package_received.emit(Marshalls.base64_to_raw(str(m.get("data", ""))), 1)
		"cmd":
			command_received.emit(int(m.get("seat", -1)), m.get("cmd", {}) as Dictionary)
		"cmds":
			for c: Variant in m.get("list", []) as Array:
				command_received.emit(-1, c as Dictionary)
		"chat":
			chat_received.emit(int(m.get("seat", -1)), str(m.get("text", "")))
