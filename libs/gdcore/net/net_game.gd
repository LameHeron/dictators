class_name NetGame
extends RefCounted
## One network game as this computer knows it: who sits where, this player's
## key and the last accepted turn (see TurnPackage). Used by play by email and
## by direct play; saved under user://net/<id>/.
##
## Turn order is the order of seats; seat i plays player i of the world
## (computer players come after the seats). Each player signs their turns with
## their own key; keys travel in the packages and are kept on first sight.

const ROOT: String = "user://net"
const MODES: Array[String] = ["email", "online", "lan"]

## Version of the game that made a package; set by the app (players of different versions are warned).
static var app_version: String = ""

var id: String = ""
var name: String = ""
var mode: String = "email"
var created: int = 0
var limit: int = 0                  # seconds a player has for a turn, 0 = no limit
var seats: Array[Dictionary] = []   # { name, email, pid, civ, key (public PEM) }
var my_seat: int = -1
var key: CryptoKey = null           # this player's private key
var last_text: String = ""          # body text of the last accepted package
var last: Dictionary = {}           # its parsed body
var last_hash: String = ""
var last_bytes: PackedByteArray = PackedByteArray()
var verified: String = ""           # how the last turn was checked: replayed | mismatch | unchecked


## A new game hosted on this computer. seats_in: [{ name, email?, civ? }] in turn order;
## the host sits in my_seat_.
static func create(game_name: String, mode_: String, seats_in: Array, limit_: int, my_seat_: int = 0) -> NetGame:
	var g := NetGame.new()
	var rnd: PackedByteArray = Crypto.new().generate_random_bytes(8)
	g.id = rnd.hex_encode()
	g.name = game_name
	g.mode = mode_
	g.created = int(Time.get_unix_time_from_system())
	g.limit = maxi(0, limit_)
	for i: int in seats_in.size():
		var s: Dictionary = seats_in[i]
		g.seats.append({"name": str(s.get("name", s.get("email", "Player %d" % (i + 1)))),
			"email": str(s.get("email", "")), "pid": i, "civ": str(s.get("civ", "")), "key": str(s.get("key", ""))})
	g.my_seat = my_seat_
	g.ensure_key()
	return g


func ensure_key() -> void:
	if key == null:
		key = TurnPackage.new_key()
	if my_seat >= 0 and my_seat < seats.size():
		seats[my_seat]["key"] = TurnPackage.public_pem(key)


func meta() -> Dictionary:
	return {"id": id, "name": name, "mode": mode, "created": created, "limit": limit, "seats": seats.duplicate(true), "version": app_version}


func _load_meta(m: Dictionary) -> void:
	id = str(m.get("id", id))
	name = str(m.get("name", name))
	mode = str(m.get("mode", mode))
	created = int(m.get("created", created))
	limit = int(m.get("limit", limit))
	var old: Array[Dictionary] = seats
	seats = []
	var src: Array = m.get("seats", []) as Array
	for i: int in src.size():
		var s: Dictionary = src[i]
		var k: String = str(s.get("key", ""))
		# A key once known for a seat is kept: a package cannot replace it.
		if i < old.size() and not str(old[i].get("key", "")).is_empty():
			k = str(old[i]["key"])
		seats.append({"name": str(s.get("name", "")), "email": str(s.get("email", "")), "pid": int(s.get("pid", i)),
			"civ": str(s.get("civ", "")), "key": k})


# ---------------------------------------------------------------- seats and turns

func seat_of_pid(pid: int) -> int:
	for i: int in seats.size():
		if int(seats[i]["pid"]) == pid:
			return i
	return -1


func seat_name(i: int) -> String:
	if i < 0 or i >= seats.size():
		return ""
	return str(seats[i]["name"])


func emails() -> PackedStringArray:
	var out: PackedStringArray = []
	for s: Dictionary in seats:
		if not str(s.get("email", "")).is_empty():
			out.append(str(s["email"]))
	return out


func my_pid() -> int:
	return int(seats[my_seat]["pid"]) if my_seat >= 0 and my_seat < seats.size() else -1


## Seat whose turn it is after the last package (-1 when a computer player or the game is over).
func current_seat() -> int:
	if last.is_empty():
		return -1
	return seat_of_pid(int(last.get("current", -1)))


func is_my_turn() -> bool:
	return my_seat >= 0 and current_seat() == my_seat and not bool(last.get("over", false))


func seq() -> int:
	return int(last.get("seq", -1))


func deadline() -> int:
	return int(last.get("deadline", 0))


## Seconds left for the current turn (-1 when there is no limit).
func time_left(now: int = -1) -> int:
	if deadline() <= 0:
		return -1
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	return maxi(0, deadline() - now)


func overdue(now: int = -1) -> bool:
	return deadline() > 0 and time_left(now) == 0


## The world after the last accepted package.
func world(data: GameData) -> World:
	if last.is_empty():
		return null
	var d: Variant = JSON.parse_string(str(last.get("state", "")))
	if not d is Dictionary:
		return null
	return World.from_dict(data, d as Dictionary)


# ---------------------------------------------------------------- making packages

## The first package: the world as it starts, sent to every player.
func make_start(w: World) -> PackedByteArray:
	return _make("start", w, [], 0, "")


## The local player's finished turn: `w` is the world after their commands and
## the end of the turn. The package is accepted here too.
func make_turn(w: World, cmds: Array) -> PackedByteArray:
	return _make("turn", w, cmds, seq() + 1, last_hash)


## Ends an overdue player's turn as it stands (allowed once the deadline passed).
func make_skip(w: World, cmds: Array = []) -> PackedByteArray:
	return _make("skip", w, cmds, seq() + 1, last_hash)


func _make(kind: String, w: World, cmds: Array, seq_: int, prev: String) -> PackedByteArray:
	ensure_key()
	var wd: Dictionary = w.to_dict()
	var state: String = Commands.canonical_json(wd)
	var now: int = int(Time.get_unix_time_from_system())
	var next_human: bool = not w.game_over and seat_of_pid(w.current) >= 0
	var body: Dictionary = {
		"v": TurnPackage.VERSION, "kind": kind, "game": meta(), "seq": seq_, "prev": prev,
		"from": my_seat, "turn": w.turn, "current": w.current, "over": w.game_over,
		"sent": now, "deadline": now + limit if limit > 0 and next_human else 0,
		"commands": cmds.duplicate(true), "key": TurnPackage.public_pem(key),
		"state": state, "state_sha": state.sha256_text(), "state_hash": Commands.hash_dict(wd),
	}
	var bytes: PackedByteArray = TurnPackage.seal(body, key)
	var pkg: Dictionary = TurnPackage.open(bytes)
	_adopt(pkg, bytes, "own")
	return bytes


# ---------------------------------------------------------------- accepting packages

## Checks a package from another player and makes it the current state.
## Returns { ok, error, verified, kind, from }. Errors: damaged, other_game,
## bad_key, bad_signature, old, duplicate, fork, not_their_turn, too_early,
## illegal_command. With `data`, the turn is replayed from the previous state and
## must give the same world ("replayed"; "mismatch" is accepted but reported:
## the sender's state wins).
func accept(bytes: PackedByteArray, data: GameData = null) -> Dictionary:
	var pkg: Dictionary = TurnPackage.open(bytes)
	if pkg.is_empty():
		return _fail("damaged")
	var body: Dictionary = pkg["body"]
	var g: Dictionary = body.get("game", {}) as Dictionary
	if int(body.get("v", 0)) != TurnPackage.VERSION or g.is_empty():
		return _fail("damaged")
	if not id.is_empty() and str(g.get("id", "")) != id:
		return _fail("other_game")
	var from: int = int(body.get("from", -1))
	var gseats: Array = g.get("seats", []) as Array
	if from < 0 or from >= gseats.size():
		return _fail("damaged")
	var pem: String = str(seats[from].get("key", "")) if from < seats.size() else ""
	if pem.is_empty():
		pem = str(body.get("key", ""))
	elif pem != str(body.get("key", "")):
		return _fail("bad_key")
	if not TurnPackage.verify(pkg, pem):
		return _fail("bad_signature")
	var state: String = str(body.get("state", ""))
	if state.sha256_text() != str(body.get("state_sha", "")):
		return _fail("damaged")
	var check := "unchecked"
	var kind: String = str(body.get("kind", ""))
	var s: int = int(body.get("seq", 0))
	if not last.is_empty():
		if str(pkg["hash"]) == last_hash:
			return _fail("duplicate")
		if s <= seq():
			return _fail("old")
		if s == seq() + 1:
			if str(body.get("prev", "")) != last_hash:
				return _fail("fork")
			var cur_seat: int = current_seat()
			if kind == "turn" and cur_seat != from:
				return _fail("not_their_turn")
			if kind == "skip" and (deadline() <= 0 or int(body.get("sent", 0)) < deadline()):
				return _fail("too_early")
			if kind == "start":
				return _fail("old")
			if data != null:
				var r: String = replay_check(data, body)
				if r == "illegal_command":
					return _fail(r)
				check = r
	_adopt(pkg, bytes, check)
	return {"ok": true, "error": "", "verified": check, "kind": kind, "from": from}


## Replays a package's commands on the last state: replayed | mismatch | illegal_command.
func replay_check(data: GameData, body: Dictionary) -> String:
	var w: World = world(data)
	if w == null:
		return "unchecked"
	w.ai = AIPlayer.new()
	var pid: int = w.current
	for c: Variant in body.get("commands", []) as Array:
		if not c is Dictionary or not Commands.check(w, c as Dictionary, pid).is_empty():
			return "illegal_command"
		Commands.apply(w, c as Dictionary)
	w.end_turn()
	return "replayed" if Commands.state_hash(w) == str(body.get("state_hash", "")) else "mismatch"


func _adopt(pkg: Dictionary, bytes: PackedByteArray, check: String) -> void:
	var body: Dictionary = pkg["body"]
	_load_meta(body["game"] as Dictionary)
	var from: int = int(body.get("from", -1))
	if from >= 0 and from < seats.size() and str(seats[from]["key"]).is_empty():
		seats[from]["key"] = str(body.get("key", ""))
	if my_seat >= 0 and key != null:
		seats[my_seat]["key"] = TurnPackage.public_pem(key)
	last = body
	last_text = str(pkg["body_text"])
	last_hash = str(pkg["hash"])
	last_bytes = bytes
	verified = check


func _fail(err: String) -> Dictionary:
	return {"ok": false, "error": err, "verified": "", "kind": "", "from": -1}


# ---------------------------------------------------------------- saving

func dir() -> String:
	return ROOT.path_join(id)


func save() -> Error:
	DirAccess.make_dir_recursive_absolute(dir())
	var f := FileAccess.open(dir().path_join("game.json"), FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify({"meta": meta(), "my_seat": my_seat, "verified": verified}, "\t"))
	f.close()
	if key != null:
		key.save(dir().path_join("key.pem"))
	if not last_bytes.is_empty():
		var lf := FileAccess.open(dir().path_join("last." + TurnPackage.FILE_EXT), FileAccess.WRITE)
		if lf != null:
			lf.store_buffer(last_bytes)
	return OK


static func load_game(game_id: String) -> NetGame:
	var base: String = ROOT.path_join(game_id)
	var txt: String = FileAccess.get_file_as_string(base.path_join("game.json"))
	var d: Variant = JSON.parse_string(txt)
	if not d is Dictionary:
		return null
	var g := NetGame.new()
	g._load_meta((d as Dictionary)["meta"] as Dictionary)
	g.my_seat = int((d as Dictionary).get("my_seat", -1))
	if FileAccess.file_exists(base.path_join("key.pem")):
		g.key = CryptoKey.new()
		if g.key.load(base.path_join("key.pem")) != OK:
			g.key = null
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(base.path_join("last." + TurnPackage.FILE_EXT))
	if not bytes.is_empty():
		var pkg: Dictionary = TurnPackage.open(bytes)
		if not pkg.is_empty():
			g._adopt(pkg, bytes, str((d as Dictionary).get("verified", "unchecked")))
	return g


## The games on this computer, the most recently changed first.
static func list_games() -> Array[NetGame]:
	var out: Array[NetGame] = []
	if not DirAccess.dir_exists_absolute(ROOT):
		return out
	for gid: String in DirAccess.get_directories_at(ROOT):
		var g: NetGame = load_game(gid)
		if g != null:
			out.append(g)
	out.sort_custom(func(a: NetGame, b: NetGame) -> bool: return int(a.last.get("sent", 0)) > int(b.last.get("sent", 0)))
	return out


## A game received in a package this computer has not seen yet (an invitation or
## any later turn). The player picks their seat with `my_seat` before saving.
static func from_package(bytes: PackedByteArray) -> NetGame:
	var pkg: Dictionary = TurnPackage.open(bytes)
	if pkg.is_empty():
		return null
	var g := NetGame.new()
	var r: Dictionary = g.accept(bytes)
	if not bool(r["ok"]):
		return null
	return g


## The game a package belongs to: its id, or "" when the bytes are not a turn.
static func game_id_of(bytes: PackedByteArray) -> String:
	var pkg: Dictionary = TurnPackage.open(bytes)
	if pkg.is_empty():
		return ""
	return str(((pkg["body"] as Dictionary).get("game", {}) as Dictionary).get("id", ""))
