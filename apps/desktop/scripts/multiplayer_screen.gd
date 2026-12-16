class_name MultiplayerScreen
extends Control
## Network games: play by email (turn files sent to every player in one mail
## thread) and direct play by a link (WebRTC over the Internet, ENet in a local
## network). Leads to the lobby, the new game screen and the game itself.

## Turn time limits offered, seconds (0 = no limit).
const LIMITS: Array[int] = [0, 120, 300, 600, 1800, 3600, 43200, 86400, 172800, 259200, 604800]

var app: Node
var join_link: String = ""         # from --join=<link>

var _box: VBoxContainer
var _name: LineEdit
var _session: NetSession = null    # the lobby being set up (handed over to NetPlay on start)
var _lobby_box: VBoxContainer = null


func _ready() -> void:
	var bg := ColorRect.new()
	bg.color = UiKit.BG_DARK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	center.add_child(scroll)
	var p := UiKit.panel(Vector2(640, 0))
	p.theme_type_variation = "DialogPanel"
	scroll.add_child(p)
	_box = UiKit.vbox(10)
	p.add_child(_box)
	var fit := func() -> void:
		var want: Vector2 = p.get_combined_minimum_size() + Vector2(14, 4)
		scroll.custom_minimum_size = Vector2(minf(want.x, size.x * 0.95), minf(want.y, size.y * 0.92))
	resized.connect(fit)
	_box.minimum_size_changed.connect(fit)
	fit.call_deferred()
	_build()
	if not join_link.is_empty():
		_join(join_link)


func _exit_tree() -> void:
	# A lobby that did not start ends with this screen.
	if _session != null and is_instance_valid(_session) and _session.game == null:
		_session.close()
		_session.queue_free()


func _build() -> void:
	UiKit.clear(_box)
	_box.add_child(UiKit.title(Data.t("mp_title")))
	var name_row := UiKit.hbox(8)
	name_row.add_child(UiKit.label(Data.t("mp_your_name")))
	_name = LineEdit.new()
	_name.text = Prefs.player_name if not Prefs.player_name.is_empty() else OS.get_environment("USER")
	_name.custom_minimum_size.x = 260
	_name.max_length = 24
	_name.text_changed.connect(func(t: String) -> void:
		Prefs.player_name = t.strip_edges()
		Prefs.save())
	name_row.add_child(_name)
	_box.add_child(name_row)

	# Play by email.
	_box.add_child(UiKit.label(Data.t("mp_email_title"), 18, UiKit.ACCENT))
	var hint := UiKit.label(Data.t("mp_email_hint"), 12, UiKit.MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size.x = 600
	_box.add_child(hint)
	var erow := UiKit.hbox(8)
	erow.add_child(UiKit.primary(Data.t("mp_email_new"), _new_email_game))
	erow.add_child(UiKit.button(Data.t("net_open_turn"), func() -> void: NetPlay.pick_turn_file(self, open_bytes)))
	erow.add_child(UiKit.button(Data.t("net_paste_turn"), func() -> void:
		var b: PackedByteArray = TurnPackage.dearmor(DisplayServer.clipboard_get())
		if b.is_empty():
			_error(Data.t("net_err_no_turn_in_clipboard"))
		else:
			open_bytes(b)))
	_box.add_child(erow)
	var games: Array[NetGame] = NetGame.list_games()
	for g: NetGame in games:
		_box.add_child(_game_row(g))

	# Direct play.
	_box.add_child(UiKit.divider())
	_box.add_child(UiKit.label(Data.t("mp_direct_title"), 18, UiKit.ACCENT))
	var hint2 := UiKit.label(Data.t("mp_direct_hint"), 12, UiKit.MUTED)
	hint2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint2.custom_minimum_size.x = 600
	_box.add_child(hint2)
	var hrow := UiKit.hbox(8)
	hrow.add_child(UiKit.primary(Data.t("mp_host_online"), func() -> void: _host("online")))
	hrow.add_child(UiKit.button(Data.t("mp_host_lan"), func() -> void: _host("lan")))
	_box.add_child(hrow)
	if not NetLink.webrtc_available():
		_box.add_child(UiKit.label(Data.t("mp_no_webrtc"), 12, Color.ORANGE))
	var jrow := UiKit.hbox(8)
	var link := LineEdit.new()
	link.placeholder_text = "dictators://join/ABC123?srv=..."
	link.custom_minimum_size.x = 420
	link.text = join_link
	# A link copied from a chat fills the field by itself.
	if link.text.is_empty() and not NetLinks.parse(DisplayServer.clipboard_get()).is_empty():
		link.text = DisplayServer.clipboard_get().strip_edges()
	jrow.add_child(link)
	jrow.add_child(UiKit.button(Data.t("mp_join"), func() -> void: _join(link.text)))
	_box.add_child(jrow)
	_box.add_child(UiKit.divider())
	_box.add_child(UiKit.menu_button(Data.t("menu_back"), func() -> void: app.call("show_main_menu")))


func _game_row(g: NetGame) -> Control:
	var row := UiKit.hbox(8)
	var seat: int = g.current_seat()
	var status: String
	if bool(g.last.get("over", false)):
		status = Data.t("net_game_over")
	elif g.is_my_turn():
		status = Data.t("net_your_turn")
	else:
		status = Data.t("net_waiting_for", [g.seat_name(seat)]) if seat >= 0 else Data.t("turn_busy")
	var lbl := UiKit.label("%s  ·  %s %d  ·  %s" % [g.name, Data.t("net_turn_word"), int(g.last.get("turn", 0)), status], 14,
		UiKit.ACCENT if g.is_my_turn() else UiKit.TEXT)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lbl)
	row.add_child(UiKit.button(Data.t("menu_continue"), func() -> void: app.call("start_net_game", g, null)))
	return row


func _error(text: String) -> void:
	Sfx.play("error")
	var box: VBoxContainer = UiKit.modal(self, Vector2(380, 0))
	var l := UiKit.label(text, 14)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 360
	box.add_child(l)
	box.add_child(UiKit.button("OK", func() -> void: NetPlay.close_modal(box)))


func _limit_picker(default_index: int) -> OptionButton:
	var ob := OptionButton.new()
	for secs: int in LIMITS:
		ob.add_item(_limit_text(secs))
	ob.selected = default_index
	return ob


static func _limit_text(secs: int) -> String:
	if secs <= 0:
		return Data.t("net_no_limit")
	if secs < 3600:
		return Data.t("mp_minutes", [secs / 60])
	if secs < 86400:
		return Data.t("mp_hours", [secs / 3600])
	return Data.t("mp_days", [secs / 86400])


func _my_name() -> String:
	var n: String = _name.text.strip_edges()
	return n if not n.is_empty() else "Player"


# ---------------------------------------------------------------- play by email

func _new_email_game() -> void:
	var box: VBoxContainer = UiKit.modal(self, Vector2(560, 0))
	box.add_child(UiKit.title(Data.t("mp_email_new")))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 8)
	box.add_child(grid)
	grid.add_child(UiKit.label(Data.t("mp_game_name")))
	var gname := LineEdit.new()
	gname.text = Data.t("mp_default_game_name", [_my_name()])
	gname.custom_minimum_size.x = 340
	grid.add_child(gname)
	grid.add_child(UiKit.label(Data.t("mp_emails")))
	var emails := TextEdit.new()
	emails.placeholder_text = "me@example.com, friend@example.com, ..."
	emails.custom_minimum_size = Vector2(340, 70)
	emails.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	grid.add_child(emails)
	grid.add_child(UiKit.label(Data.t("mp_my_email")))
	var mine := OptionButton.new()
	grid.add_child(mine)
	grid.add_child(UiKit.label(Data.t("mp_turn_limit")))
	var limit: OptionButton = _limit_picker(0)
	grid.add_child(limit)
	var order := UiKit.label("", 12, UiKit.MUTED)
	order.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	order.custom_minimum_size.x = 520
	box.add_child(order)
	var refresh := func() -> void:
		var list: PackedStringArray = NetLinks.parse_emails(emails.text)
		var keep: String = mine.get_item_text(mine.selected) if mine.selected >= 0 else ""
		mine.clear()
		for e: String in list:
			mine.add_item(e)
		var at: int = list.find(keep)
		mine.selected = at if at >= 0 else (0 if not list.is_empty() else -1)
		var lines: PackedStringArray = []
		for i: int in list.size():
			lines.append("%d. %s" % [i + 1, list[i]])
		order.text = Data.t("mp_turn_order", ["  ".join(lines)]) if not list.is_empty() else Data.t("mp_emails_hint")
	emails.text_changed.connect(refresh)
	refresh.call()
	var row := UiKit.hbox(8)
	box.add_child(row)
	row.add_child(UiKit.primary(Data.t("mp_next_map"), func() -> void:
		var list: PackedStringArray = NetLinks.parse_emails(emails.text)
		if list.size() < 2:
			_error(Data.t("mp_need_two"))
			return
		var me: int = maxi(0, mine.selected)
		var seats: Array = []
		for e: String in list:
			seats.append({"name": e.get_slice("@", 0), "email": e})
		seats[me]["name"] = _my_name()
		var setup_net: Dictionary = {"mode": "email", "name": gname.text.strip_edges(), "seats": seats, "me": me, "limit": LIMITS[maxi(0, limit.selected)]}
		var a: Node = app
		a.call("show_new_game_for", func(setup: Dictionary) -> void: MultiplayerScreen.create_game(a, setup_net, setup, null))))
	row.add_child(UiKit.button(Data.t("menu_back"), func() -> void: NetPlay.close_modal(box)))


## Builds the world for a new network game and starts it (email games also send
## the invitation: the first turn file). Direct play takes the seats from the
## session's lobby as it is now.
static func create_game(app: Node, net_setup: Dictionary, setup: Dictionary, session: NetSession) -> void:
	if session != null:
		net_setup["seats"] = session.seats_for_game()
	var seats: Array = net_setup["seats"]
	var me: int = net_setup["me"]
	var civs: Array = []
	for i: int in seats.size():
		civs.append(str(setup.get("civ", "")) if i == me else "")
	setup["seats"] = civs
	var w: World = app.call("make_world", setup)
	w.start_game()
	for i2: int in seats.size():
		seats[i2]["civ"] = w.players[i2].civ
	var g: NetGame = NetGame.create(str(net_setup["name"]), str(net_setup["mode"]), seats, int(net_setup["limit"]), me)
	if session != null:
		g.key = session.key
		g.ensure_key()
	var bytes: PackedByteArray = g.make_start(w)
	g.save()
	if session != null:
		session.start(g, bytes)
		app.call("start_net_game", g, session)
	else:
		app.call("start_net_game", g, null)
		(app.get("net") as NetPlay).send_by_mail.call_deferred(bytes)


## A turn file or mail text: the game it belongs to continues; a new game asks
## which player this is.
func open_bytes(bytes: PackedByteArray) -> void:
	var gid: String = NetGame.game_id_of(bytes)
	if gid.is_empty():
		_error(Data.t("net_err_damaged"))
		return
	var known: NetGame = NetGame.load_game(gid)
	if known != null:
		var r: Dictionary = known.accept(bytes, Data.data)
		if not bool(r["ok"]) and not str(r["error"]) in ["duplicate", "old"]:
			_error(Data.t("net_err_" + str(r["error"])))
			return
		known.save()
		app.call("start_net_game", known, null)
		return
	var g: NetGame = NetGame.from_package(bytes)
	if g == null:
		_error(Data.t("net_err_damaged"))
		return
	var box: VBoxContainer = UiKit.modal(self, Vector2(460, 0))
	box.add_child(UiKit.title(g.name))
	box.add_child(UiKit.label(Data.t("mp_who_are_you"), 14))
	for i: int in g.seats.size():
		var seat: int = i
		var taken: bool = not str(g.seats[i].get("key", "")).is_empty()
		var b := UiKit.button("%d. %s  %s  (%s)" % [i + 1, g.seat_name(i), str(g.seats[i]["email"]), Data.name_of("civilizations", str(g.seats[i]["civ"]))], func() -> void:
			g.my_seat = seat
			if not Prefs.player_name.is_empty():
				g.seats[seat]["name"] = Prefs.player_name
			g.ensure_key()
			g.save()
			NetPlay.close_modal(box)
			app.call("start_net_game", g, null))
		b.disabled = taken
		box.add_child(b)
	box.add_child(UiKit.button(Data.t("menu_back"), func() -> void: NetPlay.close_modal(box)))


# ---------------------------------------------------------------- direct play

## The session goes on without this screen: its signals no longer reach it.
func _handoff() -> void:
	if _session == null:
		return
	for sig: Signal in [_session.lobby_changed, _session.failed, _session.package_received, _session.link.hosted]:
		for c: Dictionary in sig.get_connections():
			sig.disconnect(c["callable"] as Callable)
	_session = null


func _new_session() -> NetSession:
	if _session != null and is_instance_valid(_session):
		_session.close()
		_session.queue_free()
	var s := NetSession.new()
	s.name = "NetSession"
	s.my_name = _my_name()
	s.key = TurnPackage.new_key()
	s.link.ice_servers = Prefs.ice_server_list()
	# The session lives on the App: it outlives this screen (new game screen, game).
	app.add_child(s)
	s.failed.connect(func(r: String) -> void:
		if s.game == null:
			_error(Data.t("net_err_" + r)))
	_session = s
	return s


func _host(kind: String) -> void:
	var box: VBoxContainer = UiKit.modal(self, Vector2(560, 0))
	box.add_child(UiKit.title(Data.t("mp_host_online") if kind == "online" else Data.t("mp_host_lan")))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 8)
	box.add_child(grid)
	grid.add_child(UiKit.label(Data.t("mp_game_name")))
	var gname := LineEdit.new()
	gname.text = Data.t("mp_default_game_name", [_my_name()])
	gname.custom_minimum_size.x = 340
	grid.add_child(gname)
	var server := LineEdit.new()
	if kind == "online":
		grid.add_child(UiKit.label(Data.t("mp_signaling")))
		server.text = Prefs.signaling_url if not Prefs.signaling_url.is_empty() else "ws://127.0.0.1:8787"
		server.custom_minimum_size.x = 340
		grid.add_child(server)
	grid.add_child(UiKit.label(Data.t("mp_turn_limit")))
	var limit: OptionButton = _limit_picker(0)
	grid.add_child(limit)
	var status := UiKit.label("", 13, UiKit.MUTED)
	box.add_child(status)
	_lobby_box = UiKit.vbox(6)
	box.add_child(_lobby_box)
	var row := UiKit.hbox(8)
	box.add_child(row)
	var open_btn: Button = UiKit.primary(Data.t("mp_open_room"), func() -> void: pass)
	var start_btn: Button = UiKit.primary(Data.t("mp_next_map"), func() -> void: pass)
	start_btn.disabled = true
	row.add_child(open_btn)
	row.add_child(start_btn)
	row.add_child(UiKit.button(Data.t("menu_back"), func() -> void:
		if _session != null:
			_session.close()
			_session.queue_free()
			_session = null
		NetPlay.close_modal(box)))
	open_btn.pressed.connect(func() -> void:
		open_btn.disabled = true
		var s: NetSession = _new_session()
		s.game_name = gname.text.strip_edges()
		s.limit = LIMITS[maxi(0, limit.selected)]
		s.lobby_changed.connect(func(seats: Array) -> void:
			_show_lobby(seats)
			start_btn.disabled = seats.size() < 2)
		if kind == "online":
			Prefs.signaling_url = server.text.strip_edges()
			Prefs.save()
			status.text = Data.t("mp_connecting")
			s.link.hosted.connect(func(room: String) -> void: _show_link(box, NetLinks.online(room, Prefs.signaling_url), status))
			s.failed.connect(func(_r: String) -> void: open_btn.disabled = false)
			s.host_online(Prefs.signaling_url)
		else:
			s.host_lan(Prefs.lan_port)
			_show_link(box, NetLinks.lan(_local_ip(), Prefs.lan_port), status))
	start_btn.pressed.connect(func() -> void:
		var s2: NetSession = _session
		var setup_net: Dictionary = {"mode": kind, "name": s2.game_name, "seats": [], "me": 0, "limit": s2.limit}
		_handoff()
		var a: Node = app
		a.call("show_new_game_for", func(setup: Dictionary) -> void: MultiplayerScreen.create_game(a, setup_net, setup, s2)))


func _show_link(box: VBoxContainer, link: String, status: Label) -> void:
	status.text = Data.t("mp_share_link")
	var row := UiKit.hbox(8)
	var field := LineEdit.new()
	field.text = link
	field.editable = false
	field.custom_minimum_size.x = 420
	row.add_child(field)
	row.add_child(UiKit.button(Data.t("net_copy_text"), func() -> void: DisplayServer.clipboard_set(link)))
	box.add_child(row)
	box.move_child(row, status.get_index() + 1)
	# An AI friend (Claude or another MCP client running the game's MCP seat,
	# see docs/mcp.md) joins with the same link.
	var ai := UiKit.hbox(8)
	var hint := UiKit.label(Data.t("mp_ai_friend_hint"), 12, UiKit.MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size.x = 380
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ai.add_child(hint)
	ai.add_child(UiKit.button(Data.t("mp_ai_friend_copy"), func() -> void: DisplayServer.clipboard_set(Data.t("mp_ai_friend_invite", [link]))))
	box.add_child(ai)
	box.move_child(ai, row.get_index() + 1)
	DisplayServer.clipboard_set(link)


func _show_lobby(seats: Array) -> void:
	if _lobby_box == null or not is_instance_valid(_lobby_box):
		return
	UiKit.clear(_lobby_box)
	_lobby_box.add_child(UiKit.label(Data.t("mp_players", [seats.size()]), 14, UiKit.ACCENT))
	for i: int in seats.size():
		var s: Dictionary = seats[i]
		_lobby_box.add_child(UiKit.label("%d. %s%s" % [i + 1, str(s.get("name", "")), "" if bool(s.get("online", true)) else "  (" + Data.t("net_offline") + ")"], 14))


static func _local_ip() -> String:
	for a: String in IP.get_local_addresses():
		if a.begins_with("192.168.") or a.begins_with("10.") or (a.begins_with("172.") and int(a.get_slice(".", 1)) >= 16 and int(a.get_slice(".", 1)) <= 31):
			return a
	return "127.0.0.1"


func _join(text: String) -> void:
	var l: Dictionary = NetLinks.parse(text)
	if l.is_empty():
		_error(Data.t("mp_bad_link"))
		return
	var box: VBoxContainer = UiKit.modal(self, Vector2(460, 0))
	box.add_child(UiKit.title(Data.t("mp_join")))
	var status := UiKit.label(Data.t("mp_connecting"), 13, UiKit.MUTED)
	box.add_child(status)
	_lobby_box = UiKit.vbox(6)
	box.add_child(_lobby_box)
	box.add_child(UiKit.button(Data.t("menu_back"), func() -> void:
		if _session != null:
			_session.close()
			_session.queue_free()
			_session = null
		NetPlay.close_modal(box)))
	var s: NetSession = _new_session()
	s.lobby_changed.connect(func(seats: Array) -> void:
		status.text = Data.t("mp_waiting_host", [s.game_name])
		_show_lobby(seats))
	s.package_received.connect(func(bytes: PackedByteArray, _peer: int) -> void:
		if s.game != null:
			return
		var g: NetGame = NetGame.from_package(bytes)
		if g == null:
			_error(Data.t("net_err_damaged"))
			return
		g.key = s.key
		var mine: String = s.pub_key()
		g.my_seat = g.seats.find_custom(func(st: Dictionary) -> bool: return str(st["key"]) == mine)
		if g.my_seat < 0:
			_error(Data.t("net_err_started"))
			return
		g.save()
		s.game = g
		_handoff()
		app.call("start_net_game", g, s))
	if str(l["kind"]) == "online":
		s.join_online(str(l["server"]), str(l["room"]))
	else:
		s.join_lan(str(l["host"]), int(l["port"]))
