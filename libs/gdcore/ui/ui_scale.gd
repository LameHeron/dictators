extends Node
## Autoload "UiScale": scales the whole interface to the window and the screen
## density. The UI is laid out in logical pixels for a 1280x720 base window; the
## scale is min(width / 1280, height / 720) in physical pixels, snapped to 0.25
## and clamped to 1.0..2.5, or a fixed value chosen by the player. Implemented
## with the canvas_items stretch mode and a content size that follows the window,
## so fonts are rasterized at the final size and stay sharp.
## Also owns the window: first size (80% of the screen), minimum size and fullscreen.

signal scale_changed(scale: float)

const BASE := Vector2(1280, 720)
const MIN_WINDOW := Vector2i(1024, 600)
const MIN_SCALE: float = 1.0   # auto never shrinks below 100%; 75% stays a manual choice
const MAX_SCALE: float = 2.5
const STEP: float = 0.25
const CHOICES: Array[float] = [0.0, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]  # 0 = auto
const SETTINGS_PATH: String = "user://settings.cfg"

var user_scale: float = 0.0   # 0 = automatic
var fullscreen: bool = false
var scale: float = 1.0
var _applying: bool = false


func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		user_scale = float(cfg.get_value("display", "ui_scale", 0.0))
		fullscreen = bool(cfg.get_value("display", "fullscreen", false))
	var win: Window = get_window()
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	var dpi: float = screen_density()
	if not _has_resolution_arg():
		win.min_size = Vector2i(Vector2(MIN_WINDOW) * dpi)
	if _has_resolution_arg():
		win.min_size = Vector2i(320, 240)
		win.size = _forced_size()
	elif DisplayServer.get_name() != "headless":
		if fullscreen:
			win.mode = Window.MODE_FULLSCREEN
		else:
			var screen: Rect2i = DisplayServer.screen_get_usable_rect(win.current_screen)
			var size := Vector2i((Vector2(screen.size) * 0.8).max(Vector2(win.min_size)))
			win.size = size
			win.position = screen.position + (screen.size - size) / 2
	win.size_changed.connect(apply)
	apply()


## A fixed window size from the user argument --window=WxH (screenshots, tests).
func _forced_size() -> Vector2i:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--window="):
			var parts: PackedStringArray = a.substr(9).split("x")
			if parts.size() == 2:
				return Vector2i(int(parts[0]), int(parts[1]))
	return Vector2i.ZERO


func _has_resolution_arg() -> bool:
	return _forced_size() != Vector2i.ZERO


## Physical pixels per logical point of the current screen (2 on Retina).
func screen_density() -> float:
	if DisplayServer.get_name() == "headless":
		return 1.0
	return maxf(1.0, DisplayServer.screen_get_scale(get_window().current_screen))


func auto_scale(window_size: Vector2) -> float:
	var s: float = minf(window_size.x / BASE.x, window_size.y / BASE.y)
	s = floorf(s / STEP) * STEP
	return clampf(s, MIN_SCALE, MAX_SCALE)


## Recomputes the scale for the current window size.
func apply() -> void:
	if _applying:
		return
	_applying = true
	var win: Window = get_window()
	var size := Vector2(win.size)
	var s: float = user_scale * screen_density() if user_scale > 0.0 else auto_scale(size)
	s = clampf(s, 0.5, 4.0)
	win.content_scale_size = Vector2i((size / s).floor())
	var changed: bool = not is_equal_approx(s, scale)
	scale = s
	_applying = false
	if changed:
		scale_changed.emit(s)


## Logical size of the screen area the UI lays out in.
func logical_size() -> Vector2:
	return get_viewport().get_visible_rect().size


func set_user_scale(value: float) -> void:
	user_scale = value
	_save()
	apply()


## Cycles through Auto, 75%, 100% ... 200%.
func next_choice() -> void:
	var i: int = CHOICES.find(user_scale)
	set_user_scale(CHOICES[(i + 1) % CHOICES.size()])


func label() -> String:
	if user_scale <= 0.0:
		return Data.t("menu_ui_scale_auto", [int(roundf(scale / screen_density() * 100.0))])
	return Data.t("menu_ui_scale", [int(roundf(user_scale * 100.0))])


func toggle_fullscreen() -> void:
	fullscreen = not fullscreen
	get_window().mode = Window.MODE_FULLSCREEN if fullscreen else Window.MODE_WINDOWED
	_save()


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_F and (key.meta_pressed or key.ctrl_pressed):
		toggle_fullscreen()
		get_viewport().set_input_as_handled()


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("display", "ui_scale", user_scale)
	cfg.set_value("display", "fullscreen", fullscreen)
	cfg.save(SETTINGS_PATH)
