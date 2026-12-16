class_name SoundPlayer
extends Node
## Autoload "Sfx": plays FM sounds by id. Sounds are rendered once in a
## background task and cached as AudioStreamWAV. A small player pool lets
## effects overlap; music() plays a looping theme on its own channel.

const POOL_SIZE: int = 4

var enabled: bool = true
var _library: Dictionary = {}
var _cache: Dictionary = {}
var _mutex := Mutex.new()
var _pool: Array[AudioStreamPlayer] = []
var _music: AudioStreamPlayer
var _next: int = 0
var _task: int = -1
var _pending_music: String = ""


func _ready() -> void:
	for i: int in POOL_SIZE:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_pool.append(p)
	_music = AudioStreamPlayer.new()
	_music.volume_db = -4.0
	add_child(_music)
	Prefs.ensure_loaded()
	apply_volumes()


## Sets the player volumes from Prefs (sfx_volume, music_volume).
func apply_volumes() -> void:
	for p: AudioStreamPlayer in _pool:
		p.volume_db = linear_to_db(maxf(Prefs.sfx_volume, 0.0001))
	_music.volume_db = -4.0 + linear_to_db(maxf(Prefs.music_volume, 0.0001))
	_music.stream_paused = Prefs.music_volume <= 0.0


## Sets the sound library (Data.sounds) and pre-renders it in the background.
func set_library(sounds: Dictionary) -> void:
	_mutex.lock()
	_library = sounds
	_cache.clear()
	_mutex.unlock()
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
	_task = WorkerThreadPool.add_task(_prerender)


func _prerender() -> void:
	_mutex.lock()
	var ids: Array = _library.keys()
	_mutex.unlock()
	# The title theme first: the main menu waits for it.
	ids.sort_custom(func(a: String, b: String) -> bool: return a == "title" and b != "title")
	for id: String in ids:
		_get_stream(id)


func _get_stream(id: String) -> AudioStreamWAV:
	_mutex.lock()
	if _cache.has(id):
		var cached: AudioStreamWAV = _cache[id]
		_mutex.unlock()
		return cached
	var desc: Dictionary = _library.get(id, {})
	_mutex.unlock()
	if desc.is_empty():
		return null
	var stream: AudioStreamWAV = FmSynth.to_stream(FmSynth.render(desc))
	_mutex.lock()
	_cache[id] = stream
	_mutex.unlock()
	return stream


func has_sound(id: String) -> bool:
	return _library.has(id)


func play(id: String) -> void:
	if not enabled or Prefs.sfx_volume <= 0.0 or not _library.has(id):
		return
	var stream: AudioStreamWAV = _get_stream(id)
	if stream == null:
		return
	var p: AudioStreamPlayer = _pool[_next]
	_next = (_next + 1) % _pool.size()
	p.stream = stream
	p.play()


## Plays a theme once it is rendered (rendering runs in the background, so the
## caller never blocks).
func music(id: String) -> void:
	if not enabled or not Prefs.music_enabled or not _library.has(id):
		return
	_pending_music = id


func stop_music() -> void:
	_pending_music = ""
	_music.stop()


func _process(_delta: float) -> void:
	if _pending_music.is_empty():
		return
	_mutex.lock()
	var ready: bool = _cache.has(_pending_music)
	_mutex.unlock()
	if ready:
		_music.stream = _get_stream(_pending_music)
		_music.play()
		_pending_music = ""


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
