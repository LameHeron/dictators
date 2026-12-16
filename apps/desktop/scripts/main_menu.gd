class_name MainMenu
extends Control
## Title screen: new game, load, language and sound toggles, quit.

const BACKGROUND := "res://assets/ui/menu_background.png"

var app: Node
var _box: VBoxContainer


func _ready() -> void:
	var bg := ColorRect.new()
	bg.color = UiKit.BG_DARK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	# Pixel-art landscape blended with an old sea chart (tools/gen_menu_art.py).
	var art := TextureRect.new()
	art.texture = load(BACKGROUND) as Texture2D
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(art)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var p := UiKit.panel(Vector2(380, 0))
	UiScale.scale_changed.connect(func(_s: float) -> void: _build())
	center.add_child(p)
	_box = UiKit.vbox(10)
	p.add_child(_box)
	_build()
	Data.language_changed.connect(_build)
	Sfx.music("title")


func _build() -> void:
	UiKit.clear(_box)
	var t := UiKit.label(Data.t("game_title"), 34, UiKit.ACCENT)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_box.add_child(t)
	_box.add_child(HSeparator.new())
	_box.add_child(UiKit.menu_button(Data.t("menu_new_game"), func() -> void: app.call("show_new_game")))
	var saves: Array = app.call("list_saves")
	var cont := UiKit.menu_button(Data.t("menu_continue"), func() -> void: app.call("load_game", saves[0]))
	cont.disabled = saves.is_empty()
	_box.add_child(cont)
	_box.add_child(UiKit.menu_button(Data.t("menu_load_game"), _show_loads))
	_box.add_child(UiKit.menu_button(Data.t("menu_multiplayer"), func() -> void: app.call("show_multiplayer", "")))
	_box.add_child(UiKit.menu_button(Data.t("menu_ai_friend"), func() -> void: AiFriendScreen.open(self, app)))
	_box.add_child(UiKit.menu_button(Data.t("pedia_title") + "  [F1]", func() -> void: _open_pedia()))
	_box.add_child(UiKit.menu_button(Data.t("menu_settings"), open_settings))
	_box.add_child(UiKit.divider())
	_box.add_child(UiKit.menu_button(Data.t("menu_quit"), func() -> void: get_tree().quit()))


func _open_pedia(type_name: String = "", id: String = "") -> void:
	if get_node_or_null("Infopedia") == null:
		InfopediaScreen.open(self, type_name, id)


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_F1 and get_node_or_null("Infopedia") == null:
		_open_pedia()
		get_viewport().set_input_as_handled()


func open_settings() -> SettingsScreen:
	return SettingsScreen.open(self)


func _show_loads() -> void:
	var box: VBoxContainer = UiKit.modal(self, Vector2(460, 0))
	box.add_child(UiKit.title(Data.t("menu_load_game")))
	var saves: Array = app.call("list_saves")
	if saves.is_empty():
		box.add_child(UiKit.label(Data.t("menu_no_saves")))
	for path: String in saves:
		var stamp: String = Time.get_datetime_string_from_unix_time(FileAccess.get_modified_time(path), true)
		box.add_child(UiKit.button("%s  (%s)" % [path.get_file().get_basename(), stamp], func() -> void: app.call("load_game", path)))
	box.add_child(UiKit.button(Data.t("menu_back"), func() -> void: box.get_parent().get_parent().get_parent().queue_free()))
