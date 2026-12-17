class_name SettingsScreen
extends Node
## Settings dialog with tabs: Graphics, Sound, Game (language, advisor,
## autosave) and Gameplay (unit selection, camera, turn end). Opens over the
## main menu or, from the game menu, over the game. Every change is applied and
## saved at once (Prefs, Data, UiScale); Close or Esc shuts the dialog.

const TABS: Array[String] = ["set_tab_graphics", "set_tab_sound", "set_tab_game", "set_tab_gameplay"]

var game: Node = null          # the GameScreen when opened in a game
var _root: Control             # the modal (dim + panel) this dialog lives in
var _box: VBoxContainer
var _tabs: TabContainer
var _language_at_open: String = ""


## Opens the dialog over parent. Pass the GameScreen as game when in a game.
static func open(parent: Node, game_screen: Node = null) -> SettingsScreen:
	Prefs.ensure_loaded()
	var box: VBoxContainer = UiKit.modal(parent, Vector2(620, 430))
	var s := SettingsScreen.new()
	s.name = "Settings"
	s.game = game_screen
	s._box = box
	var n: Node = box
	while n != null and n.name != "Modal":
		n = n.get_parent()
	s._root = n as Control
	s._language_at_open = Data.language
	(s._root if s._root != null else box).add_child(s)
	s._build(0)
	Data.language_changed.connect(s._on_language)
	return s


func _on_language() -> void:
	_build(_tabs.current_tab if _tabs != null else 0)


func _build(tab: int) -> void:
	UiKit.clear(_box)
	_box.add_child(UiKit.title(Data.t("set_title")))
	_tabs = TabContainer.new()
	_tabs.custom_minimum_size = Vector2(600, 330)
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_pad.call_deferred(_tabs, "TabContainer", ["tab_selected", "tab_unselected", "tab_hovered"], 14, 4)
	_box.add_child(_tabs)
	var pages: Array[VBoxContainer] = []
	for key: String in TABS:
		var page := UiKit.vbox(10)
		page.name = key
		var margin := MarginContainer.new()
		for side: String in ["left", "right", "top", "bottom"]:
			margin.add_theme_constant_override("margin_" + side, 12)
		margin.add_child(page)
		_tabs.add_child(margin)
		_tabs.set_tab_title(_tabs.get_tab_count() - 1, Data.t(key))
		pages.append(page)
	_graphics(pages[0])
	_sound(pages[1])
	_game(pages[2])
	_gameplay(pages[3])
	_tabs.current_tab = clampi(tab, 0, TABS.size() - 1)
	var row := UiKit.hbox(8)
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(UiKit.primary(Data.t("set_close"), close, 140))
	_box.add_child(row)


# ---------------------------------------------------------------- tabs

func _graphics(page: VBoxContainer) -> void:
	var labels: Array[String] = []
	for v: float in UiScale.CHOICES:
		labels.append(Data.t("set_auto") if v <= 0.0 else "%d%%" % int(roundf(v * 100.0)))
	_choice(page, "set_ui_scale", labels, maxi(0, UiScale.CHOICES.find(UiScale.user_scale)), func(i: int) -> void:
		UiScale.set_user_scale(UiScale.CHOICES[i]))
	_check(page, "set_fullscreen", UiScale.fullscreen, func(on: bool) -> void:
		if on != UiScale.fullscreen:
			UiScale.toggle_fullscreen())
	_check(page, "set_vsync", Prefs.vsync, func(on: bool) -> void:
		Prefs.vsync = on
		Prefs.apply_display()
		_changed())
	_box_divider(page)
	_pref(page, "set_grid", "show_grid")
	_pref(page, "set_resources", "show_resources")
	_pref(page, "set_yields", "show_yields")
	_pref(page, "set_era_anim", "era_animation")


func _sound(page: VBoxContainer) -> void:
	_check(page, "set_sound", Data.sound_enabled, func(on: bool) -> void:
		Data.sound_enabled = on
		Sfx.enabled = on
		Data.save_settings()
		if not on:
			Sfx.stop_music()
		elif game == null:
			Sfx.music("title"))
	_slider(page, "set_sfx_volume", Prefs.sfx_volume, func(v: float) -> void:
		Prefs.sfx_volume = v
		Sfx.apply_volumes()
		_changed(), func() -> void: Sfx.play("unit_select"))
	_box_divider(page)
	_check(page, "set_music", Prefs.music_enabled, func(on: bool) -> void:
		Prefs.music_enabled = on
		if not on:
			Sfx.stop_music()
		elif game == null:
			Sfx.music("title")
		_changed())
	_slider(page, "set_music_volume", Prefs.music_volume, func(v: float) -> void:
		Prefs.music_volume = v
		Sfx.apply_volumes()
		_changed())


func _game(page: VBoxContainer) -> void:
	# First "System (<its name>)", then every language of languages.yaml in its own name.
	var ids: Array[String] = [Data.AUTO_LANGUAGE]
	var names: Array[String] = [Data.t("set_language_auto", [_language_name(Data.system_language())])]
	for l: Variant in Data.data.languages():
		var d: Dictionary = l
		ids.append(str(d["id"]))
		names.append(str(d["name"]))
	_choice(page, "set_language", names, maxi(0, ids.find(Data.language_setting)), func(i: int) -> void:
		if ids[i] != Data.language_setting:
			Data.set_language.call_deferred(ids[i]))
	_box_divider(page)
	_pref(page, "set_advisor", "advisor")
	var labels: Array[String] = []
	for n: int in Prefs.AUTOSAVE_CHOICES:
		labels.append(Data.t("set_autosave_off") if n == 0 else Data.t("set_autosave_each") if n == 1 else Data.t("set_autosave_every", [n]))
	_choice(page, "set_autosave", labels, maxi(0, Prefs.AUTOSAVE_CHOICES.find(Prefs.autosave_every)), func(i: int) -> void:
		Prefs.autosave_every = Prefs.AUTOSAVE_CHOICES[i]
		_changed())
	_pref(page, "set_keyboard_pan", "keyboard_pan")


func _gameplay(page: VBoxContainer) -> void:
	_pref(page, "set_auto_select", "auto_select_next")
	_pref(page, "set_center", "center_on_unit")
	_pref(page, "set_auto_end", "auto_end_turn")
	var hint := UiKit.label(Data.t("set_gameplay_hint"), 12, UiKit.TEXT.darkened(0.3))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD
	hint.custom_minimum_size.x = 540
	page.add_child(hint)


# ---------------------------------------------------------------- rows

func _row(page: VBoxContainer, key: String, control: Control) -> void:
	var row := UiKit.hbox(12)
	var l := UiKit.label(Data.t(key), 14)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	row.add_child(control)
	page.add_child(row)


## Gives a control's theme styleboxes more inner room (the shared frames are tight).
func _pad(c: Control, type: String, names: Array, h: float, v: float) -> void:
	for n: String in names:
		var sb: StyleBox = c.get_theme_stylebox(n, type)
		if sb == null:
			continue
		sb = sb.duplicate()
		sb.content_margin_left = maxf(sb.content_margin_left, h)
		sb.content_margin_right = maxf(sb.content_margin_right, h)
		sb.content_margin_top = maxf(sb.content_margin_top, v)
		sb.content_margin_bottom = maxf(sb.content_margin_bottom, v)
		c.add_theme_stylebox_override(n, sb)


func _box_divider(page: VBoxContainer) -> void:
	page.add_child(HSeparator.new())


func _check(page: VBoxContainer, key: String, value: bool, on_toggle: Callable) -> CheckButton:
	var c := CheckButton.new()
	c.button_pressed = value
	c.toggled.connect(on_toggle)
	_row(page, key, c)
	return c


## A check button bound to a boolean Prefs option.
func _pref(page: VBoxContainer, key: String, option: String) -> CheckButton:
	return _check(page, key, bool(Prefs.get_value(option)), func(on: bool) -> void:
		Prefs.set_value(option, on)
		_changed())


func _choice(page: VBoxContainer, key: String, labels: Array[String], selected: int, on_select: Callable) -> OptionButton:
	var o := OptionButton.new()
	o.custom_minimum_size.x = 200
	_pad.call_deferred(o, "OptionButton", ["normal", "hover", "pressed", "focus"], 10, 3)
	for t: String in labels:
		o.add_item(t)
	o.select(selected)
	o.item_selected.connect(on_select)
	_row(page, key, o)
	return o


func _slider(page: VBoxContainer, key: String, value: float, on_change: Callable, on_release: Callable = Callable()) -> HSlider:
	var box := UiKit.hbox(8)
	var s := HSlider.new()
	s.min_value = 0
	s.max_value = 100
	s.step = 5
	s.value = roundf(value * 100.0)
	s.custom_minimum_size = Vector2(160, 20)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var num := UiKit.label("%d%%" % int(s.value), 13)
	num.custom_minimum_size.x = 44
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	s.value_changed.connect(func(v: float) -> void:
		num.text = "%d%%" % int(v)
		on_change.call(v / 100.0))
	if on_release.is_valid():
		s.drag_ended.connect(func(_changed_value: bool) -> void: on_release.call())
	box.add_child(s)
	box.add_child(num)
	_row(page, key, box)
	return s


# ---------------------------------------------------------------- apply / close

func _changed() -> void:
	Prefs.save()
	if game != null and game.has_method("apply_prefs"):
		game.call("apply_prefs")


func close() -> void:
	if Data.language_changed.is_connected(_on_language):
		Data.language_changed.disconnect(_on_language)
	var root: Node = _root if _root != null else self
	if root.get_parent() != null:
		root.get_parent().remove_child(root)
	root.queue_free()
	# The game screen draws its texts once: rebuild it in the new language.
	if game != null and Data.language != _language_at_open:
		game.get("app").call("_show_game")


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


static func _language_name(lang: String) -> String:
	for l: Variant in Data.data.languages():
		if str((l as Dictionary).get("id", "")) == lang:
			return str((l as Dictionary).get("name", lang))
	return lang
