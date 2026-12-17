extends Node
## Autoload with the game data. Registered in project.godot as "Data".
## Reloads on F5 and automatically after tools/build_data --watch rebuilds JSON.

signal reloaded
signal reload_failed(message: String)
signal language_changed

const BUILD_DIR: String = "res://assets/build"
const DATA_PATH: String = "res://assets/build/data.json"
const SOUNDS_PATH: String = "res://assets/build/sounds.json"
const INDEX_PATH: String = "res://assets/build/index.json"
const SETTINGS_PATH: String = "user://settings.cfg"
const POLL_SECONDS: float = 1.0
const AUTO_LANGUAGE: String = "auto"
const DEFAULT_LANGUAGE: String = "en"

var data: GameData = GameData.new()
var sounds: Dictionary = {}
var index: Dictionary = {}
## Language setting as saved: AUTO_LANGUAGE (follow the system) or a language id.
var language_setting: String = AUTO_LANGUAGE
## The language texts are shown in (resolved from language_setting).
var language: String = DEFAULT_LANGUAGE
var sound_enabled: bool = true
var auto_reload: bool = true

var _stamp: int = -1
var _poll_left: float = POLL_SECONDS


func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		language_setting = str(cfg.get_value("ui", "language", language_setting))
		sound_enabled = bool(cfg.get_value("ui", "sound", sound_enabled))
	reload()
	language = resolve_language(language_setting)


func _process(delta: float) -> void:
	if not auto_reload:
		return
	_poll_left -= delta
	if _poll_left > 0.0:
		return
	_poll_left = POLL_SECONDS
	if _current_stamp() != _stamp:
		reload()


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_F5:
		reload()
		get_viewport().set_input_as_handled()


func reload() -> bool:
	_stamp = _current_stamp()
	var fresh := GameData.new()
	if fresh.load_file(DATA_PATH) != OK:
		push_error(fresh.last_error)
		reload_failed.emit(fresh.last_error)
		return false
	data = fresh
	SpriteBank.data = data
	SpriteBank.clear_cache()
	sounds = _load_json(SOUNDS_PATH).get("sounds", {})
	index = _load_json(INDEX_PATH)
	reloaded.emit()
	return true


func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("ui", "language", language_setting)
	cfg.set_value("ui", "sound", sound_enabled)
	cfg.save(SETTINGS_PATH)


## Sets and saves the language: a language id, or AUTO_LANGUAGE for the system one.
func set_language(lang: String) -> void:
	language_setting = lang
	language = resolve_language(lang)
	save_settings()
	language_changed.emit()


## The language id shown for a setting: the system language for AUTO_LANGUAGE
## when the game has it, else English; an unknown id also falls back to English.
func resolve_language(setting: String) -> String:
	if setting == AUTO_LANGUAGE:
		return system_language()
	return setting if data.has_language(setting) else DEFAULT_LANGUAGE


## The OS interface language when the game has it, else English.
func system_language() -> String:
	var lang: String = OS.get_locale_language()
	return lang if data.has_language(lang) else DEFAULT_LANGUAGE


## Localized name (or another localized field) of a data item.
func text(item: Dictionary, key: String = "name") -> String:
	return GameData.text_of(item, key, language)


## Localized name of an item by type and id.
func name_of(type_name: String, id: String) -> String:
	return GameData.text_of(data.find(type_name, id), "name", language)


## UI string, formatted with args when given.
func t(key: String, args: Array = []) -> String:
	var s: String = data.ui(key, language)
	return s % args if not args.is_empty() else s


func map_paths() -> PackedStringArray:
	return PackedStringArray(index.get("maps", []) as Array)


func generator_ids() -> PackedStringArray:
	return PackedStringArray(index.get("generators", []) as Array)


func load_generator(id: String) -> Dictionary:
	return _load_json("%s/generators/%s.json" % [BUILD_DIR, id])


func map_path(rel: String) -> String:
	return "%s/maps/%s" % [BUILD_DIR, rel]


func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _current_stamp() -> int:
	return FileAccess.get_modified_time(DATA_PATH) + FileAccess.get_modified_time(SOUNDS_PATH)
