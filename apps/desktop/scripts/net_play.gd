class_name NetPlay
extends Node
## Runs a network game around the game screen: whose turn it is, recording the
## local player's commands, sending finished turns (by mail or over the direct
## connection), receiving the others' turns and the turn time limit.
## Lives on the App (it outlives the game screen); app.net points to it.

const TICK: float = 0.5
const SKIP_GRACE: int = 5         # seconds after a deadline before the host ends a silent player's turn
const MAILTO_TEXT_MAX: int = 6000 # turns smaller than this ride in the mail text itself

var app: Node
var game: NetGame
var session: NetSession = null    # direct play; null for play by email
var world: World
var screen: GameScreen = null
var turn_cmds: Array = []         # commands of the turn in progress (own or watched)
var chat_lines: Array[String] = []  # direct play: "name: text", oldest first

var _layer: CanvasLayer
var _overlay: Control
var _top: CenterContainer
var _bar: PanelContainer
var _box: HBoxContainer
var _tick: float = 0.0
var _auto_ended_seq: int = -1
var _skipping: bool = false
var _last_state: String = ""
var _chat_log: RichTextLabel = null   # the open chat window's log
var _unread: int = 0


func _ready() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 5
	add_child(_layer)
	# The bar sits centered under the game's top panel.
	_top = CenterContainer.new()
	_top.theme = app.get("ui_theme") as Theme
	_top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(_top)
	_bar = UiKit.panel()
	_top.add_child(_bar)
	_overlay = Control.new()
	_overlay.theme = app.get("ui_theme") as Theme
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(_overlay)
	_box = UiKit.hbox(10)
	_bar.add_child(_box)
	if session != null:
		session.command_received.connect(_on_remote_command)
		session.package_received.connect(func(b: PackedByteArray, peer: int) -> void: receive(b, peer))
		session.presence_changed.connect(func(_o: Array) -> void: _refresh_bar(true))
		session.chat_received.connect(_on_chat)
		session.failed.connect(_on_session_failed)
	get_window().files_dropped.connect(_on_files_dropped)
	_refresh_bar(true)


func _exit_tree() -> void:
	if get_window().files_dropped.is_connected(_on_files_dropped):
		get_window().files_dropped.disconnect(_on_files_dropped)
	if session != null and is_instance_valid(session):
		session.close()
		session.queue_free()


## Makes the last accepted package the world on screen.
func adopt() -> void:
	world = game.world(Data.data)
	world.ai = AIPlayer.new()
	turn_cmds.clear()
	_apply_lock()
	app.set("world", world)
	if screen != null and is_instance_valid(screen):
		screen.set_world(world)
	else:
		app.call("_show_game")
	_refresh_bar(true)


func _apply_lock() -> void:
	var mine: bool = game.is_my_turn()
	world.command_lock = not mine
	world.command_sink = _on_local_command if mine else Callable()


func _on_local_command(c: Dictionary) -> void:
	turn_cmds.append(c)
	if session != null:
		session.send_command(c)


## Live: another player's command, shown as it happens. The turn package that
## follows is what counts.
func _on_remote_command(_seat: int, c: Dictionary) -> void:
	if game.is_my_turn() or world.game_over:
		return
	if Commands.check(world, c, world.current).is_empty():
		Commands.apply(world, c)
		turn_cmds.append(c)
		world.changed.emit()


## The local player ends their turn (the game screen's end turn).
func end_local_turn() -> void:
	if not game.is_my_turn():
		return
	world.command_sink = Callable()
	world.end_turn()
	var bytes: PackedByteArray = game.make_turn(world, turn_cmds)
	game.save()
	if session != null:
		session.send_package(bytes)
	adopt()
	if session == null:
		send_by_mail(bytes)


## A turn package from another player (mail, file or the direct connection).
## Returns "" or an error key.
func receive(bytes: PackedByteArray, from_peer: int = 0) -> String:
	var gid: String = NetGame.game_id_of(bytes)
	if gid.is_empty():
		_notice(Data.t("net_err_damaged"), true)
		return "damaged"
	if gid != game.id:
		# A turn of another email game: open that game instead.
		app.call("open_turn_bytes", bytes)
		return ""
	var r: Dictionary = game.accept(bytes, Data.data)
	if not bool(r["ok"]):
		if str(r["error"]) != "duplicate":
			_notice(Data.t("net_err_" + str(r["error"])), true)
		return str(r["error"])
	game.save()
	if session != null and session.is_host:
		session.share_package(bytes, from_peer)
	adopt()
	if str(r["verified"]) == "mismatch":
		_notice(Data.t("net_replay_mismatch", [game.seat_name(int(r["from"]))]), true)
	if game.is_my_turn():
		Sfx.play("envoy")
		_notice(Data.t("net_your_turn_now"), false)
	return ""


# ---------------------------------------------------------------- time limit

func _process(delta: float) -> void:
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = TICK
	_place_bar()
	_refresh_bar(false)
	if game.deadline() <= 0 or world == null or world.game_over:
		return
	var now: int = int(Time.get_unix_time_from_system())
	if game.time_left(now) > 0:
		return
	# Direct play: a player whose time ran out ends their turn as it stands; the
	# host does it for a player who does not answer.
	if session == null:
		return
	if game.is_my_turn() and _auto_ended_seq != game.seq() and screen != null:
		_auto_ended_seq = game.seq()
		_notice(Data.t("net_time_up"), true)
		screen.call("_end_turn")
	elif session.is_host and not game.is_my_turn() and now - game.deadline() >= SKIP_GRACE and not _skipping:
		skip_overdue()


## Ends the current player's turn as it stands (their time is up).
func skip_overdue() -> void:
	if not game.overdue() or game.is_my_turn() or _skipping:
		return
	_skipping = true
	var w: World = world
	if session == null:
		w = game.world(Data.data)
		w.ai = AIPlayer.new()
	var cmds: Array = turn_cmds.duplicate() if session != null else []
	w.command_sink = Callable()
	w.command_lock = false
	w.end_turn()
	var bytes: PackedByteArray = game.make_skip(w, cmds)
	game.save()
	if session != null:
		session.send_package(bytes)
	adopt()
	_skipping = false
	if session == null:
		send_by_mail(bytes)


# ---------------------------------------------------------------- the bar

func _place_bar() -> void:
	var on_screen: bool = screen != null and is_instance_valid(screen)
	# Dialogs (city, trees, menus) cover the map: the bar steps aside.
	_top.visible = on_screen and screen.dialogs.get_child_count() == 0
	if on_screen:
		var top_panel: Control = screen.get("_top_panel") as Control
		_top.offset_top = (top_panel.size.y if top_panel != null else 60.0) + 6.0

## The turn button's text while another player moves.
func waiting_text() -> String:
	var seat: int = game.current_seat()
	if seat < 0:
		return Data.t("turn_busy")
	return Data.t("net_waiting_for", [game.seat_name(seat)])


func _time_text(secs: int) -> String:
	if secs < 0:
		return ""
	if secs >= 86400:
		return Data.t("net_time_days", [secs / 86400, (secs % 86400) / 3600])
	if secs >= 3600:
		return "%d:%02d:%02d" % [secs / 3600, (secs % 3600) / 60, secs % 60]
	return "%d:%02d" % [secs / 60, secs % 60]


func _refresh_bar(force: bool) -> void:
	if world == null:
		return
	var mine: bool = game.is_my_turn()
	var seat: int = game.current_seat()
	var text: String
	if world.game_over:
		text = Data.t("net_game_over")
	elif mine:
		text = Data.t("net_your_turn")
	else:
		text = waiting_text()
	var left: int = game.time_left()
	if left >= 0 and not world.game_over:
		text += "  ·  " + Data.t("net_time_left", [_time_text(left)])
	var state: String = "%s|%d|%s|%s|%d" % [mine, seat, game.overdue(), str(session.online) if session != null else "", _unread]
	if not force and state == _last_state and _box.get_child_count() > 0:
		(_box.get_child(0) as Label).text = text
		return
	_last_state = state
	UiKit.clear(_box)
	var l := UiKit.label(text, 15, UiKit.ACCENT if mine else UiKit.TEXT)
	_box.add_child(l)
	if session != null:
		var chat_text: String = Data.t("net_chat") + (" (%d)" % _unread if _unread > 0 else "")
		_box.add_child(UiKit.button(chat_text, open_chat))
		for i: int in game.seats.size():
			var on: bool = i < session.online.size() and bool(session.online[i])
			var tag := UiKit.label(("● " if on else "○ ") + game.seat_name(i), 12, UiKit.TEXT if on else UiKit.MUTED)
			tag.tooltip_text = Data.t("net_online") if on else Data.t("net_offline")
			tag.mouse_filter = Control.MOUSE_FILTER_PASS
			_box.add_child(tag)
	elif not mine and not world.game_over:
		_box.add_child(UiKit.button(Data.t("net_open_turn"), func() -> void: pick_turn_file(_layer, func(b: PackedByteArray) -> void: receive(b))))
		_box.add_child(UiKit.button(Data.t("net_paste_turn"), _paste_turn))
		if game.overdue():
			_box.add_child(UiKit.button(Data.t("net_skip_turn", [game.seat_name(seat)]), skip_overdue))
	if session == null and not mine and int(game.last.get("from", -1)) == game.my_seat:
		_box.add_child(UiKit.button(Data.t("net_resend"), func() -> void: send_by_mail(game.last_bytes)))


func _paste_turn() -> void:
	var bytes: PackedByteArray = TurnPackage.dearmor(DisplayServer.clipboard_get())
	if bytes.is_empty():
		_notice(Data.t("net_err_no_turn_in_clipboard"), true)
		return
	receive(bytes)


func _on_files_dropped(files: PackedStringArray) -> void:
	for f: String in files:
		var bytes: PackedByteArray = TurnPackage.read_any(FileAccess.get_file_as_bytes(f))
		if not bytes.is_empty():
			receive(bytes)


func _on_chat(seat: int, text: String) -> void:
	var line: String = "%s: %s" % [game.seat_name(seat), text]
	chat_lines.append(line)
	if chat_lines.size() > 100:
		chat_lines.remove_at(0)
	if seat == game.my_seat:
		_show_chat()
		return
	if _chat_log != null and is_instance_valid(_chat_log):
		_show_chat()
	else:
		_unread += 1
		_refresh_bar(true)
	Sfx.play("envoy")
	if world != null:
		_notice(line, false)


## The chat window of direct play: the log and a line to write in (Enter sends).
func open_chat() -> void:
	if session == null:
		return
	_unread = 0
	_refresh_bar(true)
	var parent: Control = screen.dialogs if screen != null and is_instance_valid(screen) else _overlay
	var box: VBoxContainer = UiKit.modal(parent, Vector2(520, 0))
	box.add_child(UiKit.title(Data.t("net_chat")))
	_chat_log = UiKit.rich()
	_chat_log.custom_minimum_size = Vector2(480, 260)
	_chat_log.scroll_following = true
	box.add_child(_chat_log)
	_show_chat()
	var row := UiKit.hbox(8)
	box.add_child(row)
	var input := LineEdit.new()
	input.placeholder_text = Data.t("net_chat_hint")
	input.max_length = 300
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(input)
	var send := func(_t: String = "") -> void:
		var t: String = input.text.strip_edges()
		if t.is_empty():
			return
		session.send_chat(t)
		# The host's own lines do not come back to it.
		if session.is_host:
			_on_chat(game.my_seat, t)
		input.clear()
	input.text_submitted.connect(send)
	row.add_child(UiKit.primary(Data.t("net_chat_send"), func() -> void: send.call()))
	box.add_child(UiKit.button(Data.t("net_done"), func() -> void:
		_chat_log = null
		close_modal(box)))
	input.grab_focus.call_deferred()


func _show_chat() -> void:
	if _chat_log == null or not is_instance_valid(_chat_log):
		return
	_chat_log.clear()
	for l: String in chat_lines:
		_chat_log.add_text(l + "\n")


func _on_session_failed(reason: String) -> void:
	_notice(Data.t("net_err_" + reason), true)
	_refresh_bar(true)


## A line in the game log for the local player.
func _notice(text: String, bad: bool) -> void:
	if bad:
		Sfx.play("error")
	if world != null and screen != null:
		world.messages.append({"turn": world.turn, "player": game.my_pid(), "key": "net_notice", "args": [text]})
		world.changed.emit()


# ---------------------------------------------------------------- play by email

## Where turn files go: Documents/Dictators/<game>/ (easy to attach to a mail).
func turn_dir() -> String:
	var base: String = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if base.is_empty():
		base = OS.get_user_data_dir()
	var safe: String = game.name.validate_filename()
	return base.path_join("Dictators").path_join(safe if not safe.is_empty() else game.id)


## Saves a package as a .cdturn file and shows how to send it to everyone.
func send_by_mail(bytes: PackedByteArray) -> void:
	var body: Dictionary = TurnPackage.open(bytes).get("body", {}) as Dictionary
	var turn: int = int(body.get("turn", 0))
	var next_seat: int = game.seat_of_pid(int(body.get("current", -1)))
	var header: String = "%s, %s %d" % [game.name, Data.t("net_turn_word"), turn]
	var text: String = TurnPackage.armor(bytes, header)
	DirAccess.make_dir_recursive_absolute(turn_dir())
	var path: String = turn_dir().path_join("%s_%03d.%s" % [game.name.validate_filename(), int(body.get("seq", 0)), TurnPackage.FILE_EXT])
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
	DisplayServer.clipboard_set(text)
	var others: PackedStringArray = []
	for i: int in game.seats.size():
		if i != game.my_seat and not str(game.seats[i]["email"]).is_empty():
			others.append(str(game.seats[i]["email"]))
	var deadline: int = int(body.get("deadline", 0))
	var mail: String = Data.t("net_mail_body", [game.name, turn, game.seat_name(next_seat) if next_seat >= 0 else "-",
		Time.get_datetime_string_from_unix_time(deadline, true) + " UTC" if deadline > 0 else Data.t("net_no_limit")])
	mail += "\n\n" + (text if text.length() <= MAILTO_TEXT_MAX else Data.t("net_mail_attach", [path.get_file()]))
	var parent: Control = screen.dialogs if screen != null and is_instance_valid(screen) else _overlay
	var box: VBoxContainer = UiKit.modal(parent, Vector2(560, 0))
	var close := func() -> void: close_modal(box)
	box.add_child(UiKit.title(Data.t("net_send_title")))
	var info := UiKit.label(Data.t("net_send_info", [", ".join(others), path]), 13)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.custom_minimum_size.x = 520
	box.add_child(info)
	var subject: String = NetLinks.mail_subject(game.name, game.id)
	box.add_child(UiKit.label(Data.t("net_send_subject", [subject]), 12, UiKit.MUTED))
	var row := UiKit.hbox(8)
	box.add_child(row)
	row.add_child(UiKit.primary(Data.t("net_open_mail"), func() -> void:
		OS.shell_open(NetLinks.mailto(others, subject, mail))
		OS.shell_show_in_file_manager(ProjectSettings.globalize_path(path))))
	row.add_child(UiKit.button(Data.t("net_copy_text"), func() -> void: DisplayServer.clipboard_set(text)))
	row.add_child(UiKit.button(Data.t("net_show_file"), func() -> void: OS.shell_show_in_file_manager(ProjectSettings.globalize_path(path))))
	box.add_child(UiKit.button(Data.t("net_done"), close))


## Closes the UiKit.modal that holds `node`.
static func close_modal(node: Node) -> void:
	var n: Node = node
	while n != null and n.name != "Modal":
		n = n.get_parent()
	if n != null:
		n.queue_free()


## A file dialog for .cdturn files; `done` gets the envelope bytes.
static func pick_turn_file(parent: Node, done: Callable) -> void:
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.use_native_dialog = true
	fd.filters = PackedStringArray(["*.%s ; Dictators" % TurnPackage.FILE_EXT, "*.txt, *.eml ; Text"])
	var docs: String = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if not docs.is_empty():
		fd.current_dir = docs.path_join("Dictators") if DirAccess.dir_exists_absolute(docs.path_join("Dictators")) else docs
	fd.file_selected.connect(func(path: String) -> void:
		var bytes: PackedByteArray = TurnPackage.read_any(FileAccess.get_file_as_bytes(path))
		fd.queue_free()
		done.call(bytes))
	fd.canceled.connect(fd.queue_free)
	parent.add_child(fd)
	fd.popup_centered_ratio(0.6)
