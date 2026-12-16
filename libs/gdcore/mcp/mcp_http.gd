class_name McpHttp
extends Node
## MCP over Streamable HTTP, the plain-JSON form: a client POSTs one message
## (or a batch) to /mcp and gets the answer as application/json; notifications
## get 202. No server-sent events: a tool that waits (wait_for_turn) holds its
## request open until it answers. Listens on 127.0.0.1 only: the server acts
## for a player and has no login.

const MAX_BODY: int = 4 * 1024 * 1024
const IDLE_TIMEOUT_MS: int = 30000      # a connection that sends nothing for this long is dropped

var server: McpServer
var port: int = 0
var path: String = "/mcp"

var _tcp: TCPServer = TCPServer.new()
var _conns: Array[Dictionary] = []     # { peer, buf, since, busy }
var _session: String = ""


## Starts listening; returns an Error. Port 0 picks a free port (see `port`).
func listen(port_: int, bind: String = "127.0.0.1") -> Error:
	var err: Error = _tcp.listen(port_, bind)
	if err == OK:
		port = _tcp.get_local_port()
		_session = Crypto.new().generate_random_bytes(12).hex_encode()
	return err


func _exit_tree() -> void:
	_tcp.stop()
	for c: Dictionary in _conns:
		(c["peer"] as StreamPeerTCP).disconnect_from_host()
	_conns.clear()


func _process(_delta: float) -> void:
	while _tcp.is_connection_available():
		_conns.append({"peer": _tcp.take_connection(), "buf": PackedByteArray(), "since": Time.get_ticks_msec(), "busy": false})
	var now: int = Time.get_ticks_msec()
	for c: Dictionary in _conns.duplicate():
		var peer: StreamPeerTCP = c["peer"]
		peer.poll()
		var st: int = peer.get_status()
		if st != StreamPeerTCP.STATUS_CONNECTED:
			_conns.erase(c)
			continue
		if bool(c["busy"]):
			continue
		var buf: PackedByteArray = c["buf"]   # a copy: packed arrays are values
		var avail: int = peer.get_available_bytes()
		if avail > 0:
			var got: Array = peer.get_partial_data(avail)
			if int(got[0]) == OK:
				buf.append_array(got[1] as PackedByteArray)
				c["buf"] = buf
				c["since"] = now
		if buf.size() > MAX_BODY + 16384:
			_send(c, 413, "text/plain", "Too large")
			continue
		var req: Dictionary = _parse(buf)
		if req.is_empty():
			if now - int(c["since"]) > IDLE_TIMEOUT_MS:
				peer.disconnect_from_host()
				_conns.erase(c)
			continue
		c["buf"] = buf.slice(int(req["length"]))
		_serve(c, req)


## A complete request in the buffer: { method, target, headers, body, length } or {}.
func _parse(buf: PackedByteArray) -> Dictionary:
	var head_end := -1
	for i: int in range(0, buf.size() - 3):
		if buf[i] == 13 and buf[i + 1] == 10 and buf[i + 2] == 13 and buf[i + 3] == 10:
			head_end = i
			break
	if head_end < 0:
		return {}
	var head: PackedStringArray = buf.slice(0, head_end).get_string_from_utf8().split("\r\n")
	var first: PackedStringArray = head[0].split(" ")
	if first.size() < 2:
		return {"method": "", "target": "", "headers": {}, "body": "", "length": head_end + 4}
	var headers: Dictionary = {}
	for i2: int in range(1, head.size()):
		var colon: int = head[i2].find(":")
		if colon > 0:
			headers[head[i2].substr(0, colon).strip_edges().to_lower()] = head[i2].substr(colon + 1).strip_edges()
	var length: int = int(str(headers.get("content-length", "0")))
	if buf.size() < head_end + 4 + length:
		return {}
	return {"method": first[0], "target": first[1], "headers": headers,
		"body": buf.slice(head_end + 4, head_end + 4 + length).get_string_from_utf8(), "length": head_end + 4 + length}


func _serve(c: Dictionary, req: Dictionary) -> void:
	var target: String = str(req["target"]).get_slice("?", 0)
	var origin: String = str((req["headers"] as Dictionary).get("origin", ""))
	# Browsers may only reach it from a local page (DNS rebinding guard).
	if not origin.is_empty() and not (origin.begins_with("http://localhost") or origin.begins_with("http://127.0.0.1")):
		_send(c, 403, "text/plain", "Forbidden origin")
		return
	if target != path:
		_send(c, 404, "text/plain", "Not found")
		return
	match str(req["method"]):
		"POST":
			c["busy"] = true
			var answered: Array = [false]
			server.handle_text(str(req["body"]), func(text: String) -> void:
				answered[0] = true
				c["busy"] = false
				_send(c, 200, "application/json", text))
			# Only notifications or client responses: nothing to answer.
			if not bool(answered[0]) and not _expects_answer(str(req["body"])):
				c["busy"] = false
				_send(c, 202, "", "")
		"DELETE":
			_send(c, 200, "text/plain", "")
		"OPTIONS":
			_send(c, 204, "", "")
		_:
			_send(c, 405, "text/plain", "Method not allowed")


static func _expects_answer(body: String) -> bool:
	var json := JSON.new()
	if json.parse(body) != OK:
		return true
	var v: Variant = json.data
	if v == null:
		return true
	var list: Array = v if v is Array else [v]
	for m: Variant in list:
		if m is Dictionary and (m as Dictionary).has("method") and (m as Dictionary).has("id"):
			return true
	return false


func _send(c: Dictionary, code: int, ctype: String, body: String) -> void:
	var peer: StreamPeerTCP = c["peer"]
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return
	var reason: String = {200: "OK", 202: "Accepted", 204: "No Content", 403: "Forbidden", 404: "Not Found",
		405: "Method Not Allowed", 413: "Payload Too Large"}.get(code, "OK")
	var bytes: PackedByteArray = body.to_utf8_buffer()
	var head: String = "HTTP/1.1 %d %s\r\nContent-Length: %d\r\nMcp-Session-Id: %s\r\nCache-Control: no-store\r\n" % [code, reason, bytes.size(), _session]
	if not ctype.is_empty():
		head += "Content-Type: %s\r\n" % ctype
	if code == 405:
		head += "Allow: POST, DELETE\r\n"
	head += "\r\n"
	peer.put_data(head.to_utf8_buffer())
	if not bytes.is_empty():
		peer.put_data(bytes)
