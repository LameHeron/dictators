class_name Prefs
extends RefCounted
## Player preferences that are not part of a saved game: graphics, audio,
## game and gameplay options. Stored in user://settings.cfg next to the
## language and sound switch (Data) and the interface scale (UiScale).
## Everything is static, so any script reads Prefs.<name> directly; call
## Prefs.load_file() once at startup and Prefs.save() after a change.

const SETTINGS_PATH: String = "user://settings.cfg"
## Autosave choices in turns; 0 turns autosave off.
const AUTOSAVE_CHOICES: Array[int] = [1, 2, 5, 10, 0]

# Graphics
static var vsync: bool = true
static var show_grid: bool = false
static var show_resources: bool = true
static var show_yields: bool = false
static var era_animation: bool = true

# Audio (volumes are linear, 0..1)
static var sfx_volume: float = 0.8
static var music_enabled: bool = true
static var music_volume: float = 0.6

# Game
static var advisor: bool = true
static var autosave_every: int = 1
static var keyboard_pan: bool = true

# Gameplay
static var auto_select_next: bool = true
static var center_on_unit: bool = true
static var auto_end_turn: bool = false

# Network games
static var player_name: String = ""
static var signaling_url: String = ""   # wss:// address of tools/signaling (direct play over the Internet)
static var ice_servers: String = ""     # JSON list of extra STUN/TURN servers for WebRTC
static var lan_port: int = 7777

## Section and key of every stored option: name -> [section, key].
const FIELDS: Dictionary = {
	"vsync": ["graphics", "vsync"],
	"show_grid": ["graphics", "show_grid"],
	"show_resources": ["graphics", "show_resources"],
	"show_yields": ["graphics", "show_yields"],
	"era_animation": ["graphics", "era_animation"],
	"sfx_volume": ["audio", "sfx_volume"],
	"music_enabled": ["audio", "music"],
	"music_volume": ["audio", "music_volume"],
	"advisor": ["game", "advisor"],
	"autosave_every": ["game", "autosave_every"],
	"keyboard_pan": ["game", "keyboard_pan"],
	"auto_select_next": ["gameplay", "auto_select_next"],
	"center_on_unit": ["gameplay", "center_on_unit"],
	"auto_end_turn": ["gameplay", "auto_end_turn"],
	"player_name": ["network", "player_name"],
	"signaling_url": ["network", "signaling_url"],
	"ice_servers": ["network", "ice_servers"],
	"lan_port": ["network", "lan_port"],
}

static var _loaded: bool = false


static func load_file(path: String = SETTINGS_PATH) -> void:
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	for name: String in FIELDS:
		var at: Array = FIELDS[name]
		var cur: Variant = get_value(name)
		var v: Variant = cfg.get_value(str(at[0]), str(at[1]), cur)
		match typeof(cur):
			TYPE_BOOL:
				set_value(name, bool(v))
			TYPE_INT:
				set_value(name, int(v))
			TYPE_FLOAT:
				set_value(name, clampf(float(v), 0.0, 1.0))
			TYPE_STRING:
				set_value(name, str(v))


static func save(path: String = SETTINGS_PATH) -> void:
	var cfg := ConfigFile.new()
	cfg.load(path)   # keep the keys Data and UiScale write
	for name: String in FIELDS:
		var at: Array = FIELDS[name]
		cfg.set_value(str(at[0]), str(at[1]), get_value(name))
	cfg.save(path)


static func ensure_loaded() -> void:
	if not _loaded:
		load_file()


static func get_value(name: String) -> Variant:
	match name:
		"vsync": return vsync
		"show_grid": return show_grid
		"show_resources": return show_resources
		"show_yields": return show_yields
		"era_animation": return era_animation
		"sfx_volume": return sfx_volume
		"music_enabled": return music_enabled
		"music_volume": return music_volume
		"advisor": return advisor
		"autosave_every": return autosave_every
		"keyboard_pan": return keyboard_pan
		"auto_select_next": return auto_select_next
		"center_on_unit": return center_on_unit
		"auto_end_turn": return auto_end_turn
		"player_name": return player_name
		"signaling_url": return signaling_url
		"ice_servers": return ice_servers
		"lan_port": return lan_port
	push_error("Prefs: unknown option %s" % name)
	return null


static func set_value(name: String, v: Variant) -> void:
	match name:
		"vsync": vsync = bool(v)
		"show_grid": show_grid = bool(v)
		"show_resources": show_resources = bool(v)
		"show_yields": show_yields = bool(v)
		"era_animation": era_animation = bool(v)
		"sfx_volume": sfx_volume = clampf(float(v), 0.0, 1.0)
		"music_enabled": music_enabled = bool(v)
		"music_volume": music_volume = clampf(float(v), 0.0, 1.0)
		"advisor": advisor = bool(v)
		"autosave_every": autosave_every = maxi(0, int(v))
		"keyboard_pan": keyboard_pan = bool(v)
		"auto_select_next": auto_select_next = bool(v)
		"center_on_unit": center_on_unit = bool(v)
		"auto_end_turn": auto_end_turn = bool(v)
		"player_name": player_name = str(v)
		"signaling_url": signaling_url = str(v)
		"ice_servers": ice_servers = str(v)
		"lan_port": lan_port = clampi(int(v), 1024, 65535)
		_:
			push_error("Prefs: unknown option %s" % name)


## STUN/TURN servers for WebRTC: the defaults plus the ones from ice_servers.
static func ice_server_list() -> Array:
	var out: Array = NetLink.DEFAULT_ICE.duplicate(true)
	var extra: Variant = JSON.parse_string(ice_servers) if not ice_servers.is_empty() else null
	if extra is Array:
		out.append_array(extra as Array)
	return out


## True when the game should autosave at the start of this turn.
static func autosave_due(turn: int) -> bool:
	return autosave_every > 0 and turn % autosave_every == 0


## Applies the options that belong to the window (vsync).
static func apply_display() -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
