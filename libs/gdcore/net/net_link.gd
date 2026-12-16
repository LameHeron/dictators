class_name NetLink
extends Node
## Direct connection between the computers of a game, in a star around the host
## (peer 1): WebRTC through a signaling server (NAT traversal with STUN, TURN
## when set) or ENet in a local network. Carries JSON messages of any size
## (split into chunks). Clients talk to the host only; the host relays.

signal hosted(room: String)            # online host: the room is open, share the link
signal connected(my_id: int)           # this computer is in the game (host: at once)
signal peer_joined(id: int)
signal peer_left(id: int)
signal message(from: int, msg: Dictionary)
signal failed(reason: String)          # no_webrtc, no_server, no_room, room_full, closed, lost, bind

const CHUNK: int = 16000
const MAGIC: int = 0xCD
const DEFAULT_ICE: Array = [{"urls": ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"]}]

var my_id: int = 0
var room: String = ""
var kind: String = ""                  # online | lan
var ice_servers: Array = DEFAULT_ICE.duplicate(true)

var _peer: MultiplayerPeer = null
var _rtc: WebRTCMultiplayerPeer = null
var _sig: WebSocketPeer = null
var _sig_open: bool = false
var _conns: Dictionary = {}            # peer id -> WebRTCPeerConnection
var _next_msg: int = 1
var _parts: Dictionary = {}            # "from:msg" -> { count, got: { idx: bytes } }
var _closing: bool = false


## True when WebRTC works here (desktop builds need the webrtc-native extension:
## `make webrtc`).
static func webrtc_available() -> bool:
	if not ClassDB.class_exists("WebRTCPeerConnection"):
		return false
	var c := WebRTCPeerConnection.new()
	var ok: bool = c.initialize({}) == OK
	c.close()
	return ok


func is_host() -> bool:
	return my_id == 1


func is_open() -> bool:
	return _peer != null and _peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


# ---------------------------------------------------------------- starting

func host_online(server_url: String) -> void:
	kind = "online"
	if not webrtc_available():
		failed.emit("no_webrtc")
		return
	_open_signaling(server_url.trim_suffix("/") + "/host", {"type": "host"})


func join_online(server_url: String, room_: String) -> void:
	kind = "online"
	if not webrtc_available():
		failed.emit("no_webrtc")
		return
	_open_signaling(server_url.trim_suffix("/") + "/join/" + room_.to_upper(), {"type": "join", "room": room_.to_upper()})


func host_lan(port: int = NetLinks.DEFAULT_PORT) -> void:
	kind = "lan"
	var e := ENetMultiplayerPeer.new()
	if e.create_server(port, 16) != OK:
		failed.emit("bind")
		return
	_use_peer(e)
	my_id = 1
	connected.emit(1)


func join_lan(host: String, port: int = NetLinks.DEFAULT_PORT) -> void:
	kind = "lan"
	var e := ENetMultiplayerPeer.new()
	if e.create_client(host, port) != OK:
		failed.emit("lost")
		return
	_use_peer(e)


func close() -> void:
	_closing = true
	if _peer != null:
		_peer.close()
	_peer = null
	_rtc = null
	for c: WebRTCPeerConnection in _conns.values():
		c.close()
	_conns.clear()
	if _sig != null:
		_sig.close()
	_sig = null


func _exit_tree() -> void:
	close()


func _use_peer(p: MultiplayerPeer) -> void:
	_peer = p
	p.peer_connected.connect(_on_peer_connected)
	p.peer_disconnected.connect(_on_peer_disconnected)


func _on_peer_connected(id: int) -> void:
	if my_id == 0 and id == 1:
		my_id = _peer.get_unique_id()
		connected.emit(my_id)
	elif my_id == 1:
		peer_joined.emit(id)


func _on_peer_disconnected(id: int) -> void:
	if id == 1 and my_id != 1:
		failed.emit("lost")
	else:
		peer_left.emit(id)
	if _conns.has(id):
		_conns.erase(id)


# ---------------------------------------------------------------- signaling

func _open_signaling(url: String, first: Dictionary) -> void:
	_sig = WebSocketPeer.new()
	_sig_open = false
	var tls: TLSOptions = TLSOptions.client() if url.begins_with("wss://") else null
	if _sig.connect_to_url(url, tls) != OK:
		failed.emit("no_server")
		_sig = null
		return
	set_meta("first", first)


func _sig_send(msg: Dictionary) -> void:
	if _sig != null and _sig.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_sig.send_text(JSON.stringify(msg))


func _poll_signaling() -> void:
	if _sig == null:
		return
	_sig.poll()
	var st: int = _sig.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN and not _sig_open:
		_sig_open = true
		_sig_send(get_meta("first") as Dictionary)
	elif st == WebSocketPeer.STATE_CLOSED:
		_sig = null
		if not _sig_open:
			failed.emit("no_server")
		elif my_id == 0:
			failed.emit("closed")
		return
	while _sig != null and _sig.get_available_packet_count() > 0:
		var m: Variant = JSON.parse_string(_sig.get_packet().get_string_from_utf8())
		if m is Dictionary:
			_on_signal(m as Dictionary)


func _on_signal(m: Dictionary) -> void:
	match str(m.get("type", "")):
		"hosted":
			room = str(m["room"])
			_rtc = WebRTCMultiplayerPeer.new()
			_rtc.create_server()
			_use_peer(_rtc)
			my_id = 1
			hosted.emit(room)
			connected.emit(1)
		"joined":
			room = str(m["room"])
			_rtc = WebRTCMultiplayerPeer.new()
			_rtc.create_client(int(m["id"]))
			_use_peer(_rtc)
			_new_conn(1)
		"peer":
			# The host offers a connection to every newcomer.
			if my_id == 1:
				var c: WebRTCPeerConnection = _new_conn(int(m["id"]))
				c.create_offer()
		"signal":
			var from: int = int(m.get("from", 0))
			var data: Dictionary = m.get("data", {}) as Dictionary
			if not _conns.has(from):
				if my_id == 1:
					return
				_new_conn(from)
			var conn: WebRTCPeerConnection = _conns[from]
			if data.has("sdp"):
				conn.set_remote_description(str(data["sdp_type"]), str(data["sdp"]))
			elif data.has("name"):
				conn.add_ice_candidate(str(data["media"]), int(data["index"]), str(data["name"]))
		"left":
			pass
		"closed":
			if my_id != 1 and not is_open():
				failed.emit("closed")
		"error":
			failed.emit(str(m.get("code", "no_room")))


func _new_conn(id: int) -> WebRTCPeerConnection:
	var c := WebRTCPeerConnection.new()
	c.initialize({"iceServers": ice_servers})
	c.session_description_created.connect(func(type: String, sdp: String) -> void:
		c.set_local_description(type, sdp)
		_sig_send({"type": "signal", "to": id, "data": {"sdp_type": type, "sdp": sdp}}))
	c.ice_candidate_created.connect(func(media: String, index: int, cname: String) -> void:
		_sig_send({"type": "signal", "to": id, "data": {"media": media, "index": index, "name": cname}}))
	_rtc.add_peer(c, id)
	_conns[id] = c
	return c


# ---------------------------------------------------------------- messages

## Sends a message to a peer (0: every peer this computer is connected to).
func send(to: int, msg: Dictionary) -> void:
	if not is_open():
		return
	var raw: PackedByteArray = JSON.stringify(msg).to_utf8_buffer()
	var count: int = maxi(1, ceili(float(raw.size()) / CHUNK))
	var mid: int = _next_msg
	_next_msg = (_next_msg + 1) % 0x7fffffff
	_peer.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
	_peer.transfer_channel = 0
	_peer.set_target_peer(to)
	for i: int in count:
		var head := PackedByteArray()
		head.resize(9)
		head.encode_u8(0, MAGIC)
		head.encode_u32(1, mid)
		head.encode_u16(5, i)
		head.encode_u16(7, count)
		head.append_array(raw.slice(i * CHUNK, mini(raw.size(), (i + 1) * CHUNK)))
		_peer.put_packet(head)


func _process(_delta: float) -> void:
	_poll_signaling()
	if _peer == null:
		return
	_peer.poll()
	if _peer == null:
		return
	if _peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED and kind == "lan" and my_id == 0 and not _closing:
		failed.emit("lost")
		_peer = null
		return
	while _peer != null and _peer.get_available_packet_count() > 0:
		var from: int = _peer.get_packet_peer()
		var pkt: PackedByteArray = _peer.get_packet()
		if pkt.size() < 9 or pkt.decode_u8(0) != MAGIC:
			continue
		var key: String = "%d:%d" % [from, pkt.decode_u32(1)]
		var count: int = pkt.decode_u16(7)
		var part: Dictionary = _parts.get(key, {"count": count, "got": {}})
		(part["got"] as Dictionary)[pkt.decode_u16(5)] = pkt.slice(9)
		if (part["got"] as Dictionary).size() < count:
			_parts[key] = part
			continue
		_parts.erase(key)
		var raw := PackedByteArray()
		for i: int in count:
			raw.append_array((part["got"] as Dictionary)[i] as PackedByteArray)
		var m: Variant = JSON.parse_string(raw.get_string_from_utf8())
		if m is Dictionary:
			message.emit(from, m as Dictionary)
