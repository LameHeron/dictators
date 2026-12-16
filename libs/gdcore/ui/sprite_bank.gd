class_name SpriteBank
extends RefCounted
## Sprite textures of game objects. Every object folder
## assets/objects/<type>/<id>/ may hold PNGs; tools/build_data lists them in the
## item's "sprites" map (file stem -> res:// path), so nothing here guesses file
## names. A missing sprite returns null and callers fall back to procedural art.
## DataService sets `data` on every (re)load.

static var data: GameData = null
static var _cache: Dictionary = {}


## Texture of an object's sprite: name "sprite" is the main picture; other names
## are extra pictures in the same folder (e.g. city_1 and walls for city_center).
static func get_texture(type_name: String, id: String, name: String = "sprite") -> Texture2D:
	var key: String = "%s/%s/%s" % [type_name, id, name]
	if _cache.has(key):
		return _cache[key]
	var tex: Texture2D = null
	var path: String = sprite_path(type_name, id, name)
	if not path.is_empty() and ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	_cache[key] = tex
	return tex


static func sprite_path(type_name: String, id: String, name: String = "sprite") -> String:
	if data == null or id.is_empty():
		return ""
	var sprites: Dictionary = data.find(type_name, id).get("sprites", {})
	return str(sprites.get(name, ""))


## City picture tier for a population size: 1 (small) to 3 (large).
static func city_tier(size: int) -> int:
	if size >= 8:
		return 3
	if size >= 4:
		return 2
	return 1


static func clear_cache() -> void:
	_cache.clear()
