class_name GameData
extends RefCounted
## Registry of game data built by tools/build_data into assets/build/data.json.
## Keeps every type as a list in declaration order plus an index by id, and
## singleton config objects (rules, strings).

const FORMAT_VERSION: int = 2

var _types: Dictionary = {}   # type -> Array (items in YAML order)
var _index: Dictionary = {}   # type -> { id -> Dictionary }
var _config: Dictionary = {}  # key -> Dictionary (rules, strings, ...)
var last_error: String = ""


static func from_file(path: String) -> GameData:
	var gd := GameData.new()
	if gd.load_file(path) != OK:
		push_error(gd.last_error)
		return null
	return gd


func load_file(path: String) -> Error:
	if not FileAccess.file_exists(path):
		last_error = "Missing data file %s. Run tools/build_data." % path
		return ERR_FILE_NOT_FOUND
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		last_error = "%s:%d: %s" % [path, json.get_error_line(), json.get_error_message()]
		return ERR_PARSE_ERROR
	if typeof(json.data) != TYPE_DICTIONARY:
		last_error = "%s: expected an object at the top level" % path
		return ERR_INVALID_DATA
	return load_dict(json.data as Dictionary)


func load_dict(root: Dictionary) -> Error:
	var fmt: int = int(root.get("format", 0))
	if fmt != FORMAT_VERSION:
		last_error = "Data format %d, expected %d. Rebuild the data." % [fmt, FORMAT_VERSION]
		return ERR_INVALID_DATA
	var types: Dictionary = root.get("types", {})
	var new_types: Dictionary = {}
	var new_index: Dictionary = {}
	for type_name: String in types:
		var items: Array = types[type_name]
		var by_id: Dictionary = {}
		for item: Dictionary in items:
			var id: String = item.get("id", "")
			if id.is_empty() or by_id.has(id):
				last_error = "Type %s: empty or duplicate id '%s'" % [type_name, id]
				return ERR_INVALID_DATA
			by_id[id] = item
		new_types[type_name] = items
		new_index[type_name] = by_id
	_types = new_types
	_index = new_index
	_config = root.get("config", {})
	last_error = ""
	return OK


func type_names() -> PackedStringArray:
	return PackedStringArray(_types.keys())


func has_type(type_name: String) -> bool:
	return _types.has(type_name)


## All items of a type in declaration order.
func all(type_name: String) -> Array:
	return _types.get(type_name, [])


func ids(type_name: String) -> PackedStringArray:
	var out := PackedStringArray()
	for item: Dictionary in all(type_name):
		out.append(item["id"])
	return out


func has_item(type_name: String, id: String) -> bool:
	return _index.has(type_name) and (_index[type_name] as Dictionary).has(id)


## Item by id. Logs an error and returns an empty dictionary for unknown ids.
func get_item(type_name: String, id: String) -> Dictionary:
	if not has_item(type_name, id):
		push_error("GameData: no %s '%s'" % [type_name, id])
		return {}
	return _index[type_name][id]


## Item by id or an empty dictionary, without logging.
func find(type_name: String, id: String) -> Dictionary:
	if not has_item(type_name, id):
		return {}
	return _index[type_name][id]


func index_of(type_name: String, id: String) -> int:
	var i := 0
	for item: Dictionary in all(type_name):
		if item["id"] == id:
			return i
		i += 1
	return -1


func config(key: String) -> Dictionary:
	var v: Variant = _config.get(key, {})
	return v if v is Dictionary else {}


## Interface languages from assets/config/languages.yaml: [{id, name}, ...].
func languages() -> Array:
	var v: Variant = _config.get("languages", [])
	return v if v is Array else []


func has_language(lang: String) -> bool:
	for l: Variant in languages():
		if l is Dictionary and str((l as Dictionary).get("id", "")) == lang:
			return true
	return false


## Rule value by dotted path, e.g. rule("city.min_distance").
func rule(path: String, default: Variant = null) -> Variant:
	var node: Variant = _config.get("rules", {})
	for part: String in path.split("."):
		if node is Dictionary and (node as Dictionary).has(part):
			node = (node as Dictionary)[part]
		else:
			return default
	return node


func rule_int(path: String, default: int = 0) -> int:
	return int(rule(path, default))


## Integer field of an item (JSON numbers arrive as floats).
static func int_of(item: Dictionary, key: String, default: int = 0) -> int:
	var v: Variant = item.get(key, default)
	return default if v == null else int(v)


## Localized string of a field shaped like { en: ..., ru: ... }.
static func text_of(item: Dictionary, key: String, lang: String) -> String:
	var v: Variant = item.get(key)
	if v is Dictionary:
		var d: Dictionary = v
		return str(d.get(lang, d.get("en", "")))
	return "" if v == null else str(v)


## UI string from strings.yaml.
func ui(key: String, lang: String) -> String:
	var strings: Dictionary = config("strings")
	if not strings.has(key):
		return key
	var d: Dictionary = strings[key]
	return str(d.get(lang, d.get("en", key)))
