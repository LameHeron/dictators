class_name NetLinks
extends RefCounted
## Join links and mail addresses of network games.
##   dictators://join/<ROOM>?srv=<signaling server URL>   direct play over WebRTC
##   dictators://lan/<host>:<port>                        direct play in a local network (ENet)

const SCHEME: String = "dictators://"
const ROOM_CHARS: String = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"   # no 0/O, 1/I
const DEFAULT_PORT: int = 7777


static func online(room: String, server: String) -> String:
	return "%sjoin/%s?srv=%s" % [SCHEME, room, server.uri_encode()]


static func lan(host: String, port: int = DEFAULT_PORT) -> String:
	return "%slan/%s:%d" % [SCHEME, host, port]


## { kind: online, room, server } | { kind: lan, host, port } | {} for anything else.
static func parse(link: String) -> Dictionary:
	var l: String = link.strip_edges()
	if not l.begins_with(SCHEME):
		return {}
	l = l.substr(SCHEME.length())
	if l.begins_with("join/"):
		var rest: String = l.substr(5)
		var room: String = rest
		var server := ""
		var q: int = rest.find("?")
		if q >= 0:
			room = rest.substr(0, q)
			for kv: String in rest.substr(q + 1).split("&"):
				if kv.begins_with("srv="):
					server = kv.substr(4).uri_decode()
		room = room.trim_suffix("/").to_upper()
		if room.is_empty():
			return {}
		return {"kind": "online", "room": room, "server": server}
	if l.begins_with("lan/"):
		var hp: String = l.substr(4).trim_suffix("/")
		var colon: int = hp.rfind(":")
		var host: String = hp if colon < 0 else hp.substr(0, colon)
		var port: int = DEFAULT_PORT if colon < 0 else int(hp.substr(colon + 1))
		if host.is_empty() or port <= 0 or port > 65535:
			return {}
		return {"kind": "lan", "host": host, "port": port}
	return {}


static func new_room() -> String:
	var bytes: PackedByteArray = Crypto.new().generate_random_bytes(6)
	var out := ""
	for b: int in bytes:
		out += ROOM_CHARS[b % ROOM_CHARS.length()]
	return out


## Addresses from text separated by commas, semicolons, spaces or new lines;
## anything that does not look like an address is left out.
static func parse_emails(text: String) -> PackedStringArray:
	var out: PackedStringArray = []
	var re := RegEx.create_from_string("^[^@\\s,;<>]+@[^@\\s,;<>]+\\.[^@\\s,;<>]+$")
	for part: String in text.replace(";", ",").replace("\n", ",").replace(" ", ",").split(","):
		var e: String = part.strip_edges()
		if not e.is_empty() and re.search(e) != null and not out.has(e.to_lower()):
			out.append(e.to_lower())
	return out


## A mailto: link to every player with the game's subject, so every turn of a
## game lands in one mail thread.
static func mailto(emails: PackedStringArray, subject: String, body: String) -> String:
	return "mailto:%s?subject=%s&body=%s" % [",".join(emails), subject.uri_encode(), body.uri_encode()]


## The subject line shared by all mails of a game (mail clients thread by it).
static func mail_subject(game_name: String, game_id: String) -> String:
	return "Dictators: %s [#%s]" % [game_name, game_id.substr(0, 8)]
