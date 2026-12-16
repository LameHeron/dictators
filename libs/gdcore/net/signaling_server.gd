class_name SignalingServer
extends Node
## A small WebSocket signaling server for direct play: it only passes connection
## offers between players of a room until WebRTC connects them. The protocol is
## the same as tools/signaling (the Cloudflare Worker used over the Internet);
## this one runs for tests and local development: `make signaling`.
##
## Client -> server:  { type: host }                  -> { type: hosted, room, id: 1 }
##                    { type: join, room }            -> { type: joined, room, id } (others get { type: peer, id })
##                    { type: signal, to, data }      -> the peer `to` gets { type: signal, from, data }
## Server -> client:  { type: left, id }  { type: closed } (the host left)  { type: error, code }

const MAX_PEERS: int = 16

var port: int = 0
var _tcp := TCPServer.new()
var _pending: Array[WebSocketPeer] = []
var _clients: Dictionary = {}   # WebSocketPeer -> { room, id }
var _rooms: Dictionary = {}     # room -> { next: int, peers: { id: WebSocketPeer } }


func start(port_: int, bind: String = "*") -> Error:
	var err: Error = _tcp.listen(port_, bind)
	if err == OK:
		port = _tcp.get_local_port()
	return err


func stop() -> void:
	for ws: WebSocketPeer in _clients.keys():
		ws.close()
	_clients.clear()
	_rooms.clear()
	_tcp.stop()


func _process(_delta: float) -> void:
	poll()


func poll() -> void:
	while _tcp.is_connection_available():
		var ws := WebSocketPeer.new()
		if ws.accept_stream(_tcp.take_connection()) == OK:
			_pending.append(ws)
	for ws: WebSocketPeer in _pending.duplicate():
		ws.poll()
		match ws.get_ready_state():
			WebSocketPeer.STATE_OPEN:
				_pending.erase(ws)
				_clients[ws] = {"room": "", "id": 0}
			WebSocketPeer.STATE_CLOSED:
				_pending.erase(ws)
	for ws2: WebSocketPeer in _clients.keys():
		ws2.poll()
		if ws2.get_ready_state() == WebSocketPeer.STATE_CLOSED:
			_drop(ws2)
			continue
		while ws2.get_available_packet_count() > 0:
			var msg: Variant = JSON.parse_string(ws2.get_packet().get_string_from_utf8())
			if msg is Dictionary:
				_handle(ws2, msg as Dictionary)


func _send(ws: WebSocketPeer, msg: Dictionary) -> void:
	ws.send_text(JSON.stringify(msg))


func _handle(ws: WebSocketPeer, msg: Dictionary) -> void:
	var me: Dictionary = _clients[ws]
	match str(msg.get("type", "")):
		"host":
			if not str(me["room"]).is_empty():
				return
			var room: String = NetLinks.new_room()
			while _rooms.has(room):
				room = NetLinks.new_room()
			_rooms[room] = {"next": 2, "peers": {1: ws}}
			me["room"] = room
			me["id"] = 1
			_send(ws, {"type": "hosted", "room": room, "id": 1})
		"join":
			var room2: String = str(msg.get("room", "")).to_upper()
			if not _rooms.has(room2):
				_send(ws, {"type": "error", "code": "no_room"})
				return
			var r: Dictionary = _rooms[room2]
			var peers: Dictionary = r["peers"]
			if peers.size() >= MAX_PEERS:
				_send(ws, {"type": "error", "code": "room_full"})
				return
			var id: int = int(r["next"])
			r["next"] = id + 1
			for other: int in peers:
				_send(peers[other] as WebSocketPeer, {"type": "peer", "id": id})
			peers[id] = ws
			me["room"] = room2
			me["id"] = id
			_send(ws, {"type": "joined", "room": room2, "id": id})
		"signal":
			var room3: String = str(me["room"])
			if room3.is_empty() or not _rooms.has(room3):
				return
			var peers3: Dictionary = _rooms[room3]["peers"]
			var to: int = int(msg.get("to", 0))
			if peers3.has(to):
				_send(peers3[to] as WebSocketPeer, {"type": "signal", "from": int(me["id"]), "data": msg.get("data", {})})


func _drop(ws: WebSocketPeer) -> void:
	var me: Dictionary = _clients[ws]
	_clients.erase(ws)
	var room: String = str(me["room"])
	if room.is_empty() or not _rooms.has(room):
		return
	var peers: Dictionary = _rooms[room]["peers"]
	peers.erase(int(me["id"]))
	for other: int in peers:
		_send(peers[other] as WebSocketPeer, {"type": "closed"} if int(me["id"]) == 1 else {"type": "left", "id": int(me["id"])})
	if int(me["id"]) == 1 or peers.is_empty():
		_rooms.erase(room)
