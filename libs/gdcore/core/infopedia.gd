class_name Infopedia
extends RefCounted
## The in-game encyclopedia, built from GameData alone so it always matches the
## YAML in assets/objects: categories, sorted entries with group headings, cross
## references in both directions ("needs" and "needed by"), search, and concept
## articles from assets/config/pedia.yaml. Screens only render what this returns.
##
## A new object type in assets/objects appears as its own category with no code
## change: its references are found by field name (REFS) and its numbers are
## shown when a "pedia_f_<field>" UI string exists.

const CONCEPTS: String = "concepts"

## Category order. Types not listed here (new YAML types) follow at the end.
## "wonders", "projects" and "megaprojects" are views of the buildings type.
const ORDER: Array[String] = ["concepts", "units", "buildings", "wonders", "projects", "megaprojects", "districts", "improvements",
	"terrain", "features", "resources", "soils", "natural_wonders", "techs", "civics", "governments", "eras",
	"beliefs", "great_people", "specialists", "civilizations"]

## Field name -> the type its ids belong to; "@self" is the item's own type.
## Applies at any depth: tile.terrain, yields_tech[].tech, effects[].specialist...
const REFS: Dictionary = {
	"requires_tech": "techs", "tech": "techs", "start_techs": "techs",
	"requires_civic": "civics", "civic": "civics",
	"requires": "@self", "replaces": "@self",
	"requires_resource": "resources", "resource": "resources", "plantation": "resources", "produces_resource": "resources",
	"requires_building": "buildings", "requires_project": "buildings", "building": "buildings",
	"district": "districts", "near_district": "districts",
	"obsoleted_by": "units", "start_units": "units", "unit": "units",
	"upgrades_from": "improvements", "improvement": "improvements",
	"unique_to": "civilizations", "era": "eras",
	"terrain": "terrain", "near_terrain": "terrain", "drifts": "terrain",
	"soil": "soils", "specialists": "specialists", "specialist": "specialists",
	"government": "governments", "extract_tech": "techs",
}

## adjacency[].match -> type of adjacency[].id
const MATCH_TYPES: Dictionary = {"terrain": "terrain", "resource": "resources", "district": "districts",
	"feature": "features", "natural_wonder": "natural_wonders", "improvement": "improvements", "building": "buildings"}

## Fields that are never references or numbers to show.
const SKIP: Array[String] = ["id", "name", "description", "sprites", "sounds", "color", "glyph", "pattern",
	"blend_priority", "sprite_kind", "order", "features", "microclimate", "deposits", "key", "city_names"]

## Numbers and flags shown first, in this order; other fields follow in YAML order.
const FACT_ORDER: Array[String] = ["era", "cost", "attack", "defense", "moves", "domain", "kind", "type", "layer",
	"upkeep", "build_turns", "move_cost", "vision", "fuel", "cargo", "max_rate", "tourism", "power", "fertility",
	"start_year", "size", "frequency"]

var data: GameData
var _back: Dictionary = {}     # "type/id" -> Array of {type, id, field}
var _era_of: Dictionary = {}   # "type/id" -> era id (own or of the technology/civic it needs)
var _eras: PackedStringArray = []


func _init(game_data: GameData) -> void:
	data = game_data
	_eras = data.ids("eras")
	_index()


# ---------------------------------------------------------------- categories

## Every category with something in it, in ORDER, then any other type.
func categories() -> PackedStringArray:
	var out: PackedStringArray = []
	for c: String in ORDER:
		if not entries(c).is_empty():
			out.append(c)
	for t: String in data.type_names():
		if not ORDER.has(t) and not data.all(t).is_empty():
			out.append(t)
	return out


## The data type behind a category ("wonders" -> "buildings").
static func type_of(category: String) -> String:
	return "buildings" if category in ["wonders", "projects", "megaprojects"] else category


## The category an object is listed under.
func category_of(type_name: String, id: String) -> String:
	if type_name == "buildings":
		var item: Dictionary = data.find(type_name, id)
		if bool(item.get("project", false)):
			return "projects"
		if bool(item.get("wonder", false)):
			return "wonders"
		if item.has("megaproject"):
			return "megaprojects"
	return type_name


## Entries of a category, sorted, each {type, id, group}; group is [kind, id] of the
## heading the entry stands under ("" kind: no heading).
func entries(category: String) -> Array:
	if category == CONCEPTS:
		var out: Array = []
		for c: Dictionary in concepts():
			out.append({"type": CONCEPTS, "id": str(c["id"]), "group": ["", ""]})
		return out
	var type_name: String = type_of(category)
	var items: Array = []
	for item: Dictionary in data.all(type_name):
		if category_of(type_name, str(item["id"])) == category:
			items.append(item)
	var rows: Array = []
	for i: int in items.size():
		var item: Dictionary = items[i]
		var g: Array = _group(category, item)
		rows.append({"type": type_name, "id": str(item["id"]), "group": g, "_k": [_group_rank(g), str(g[1]), _sort_cost(category, item), i]})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ka: Array = a["_k"]
		var kb: Array = b["_k"]
		for j: int in ka.size():
			if ka[j] != kb[j]:
				return ka[j] < kb[j]
		return false)
	for r: Dictionary in rows:
		r.erase("_k")
	return rows


func _group(category: String, item: Dictionary) -> Array:
	if category == "units" and item.get("buildable", true) == false:
		return ["special", ""]
	match category:
		"units", "techs", "civics", "wonders", "megaprojects", "great_people":
			var era: String = era_of(category if not category in ["wonders", "megaprojects"] else "buildings", str(item["id"]))
			return ["eras", era] if not era.is_empty() else ["", ""]
		"buildings":
			return ["districts", str(item.get("district", ""))]
		"resources":
			return ["res_kind", str(item.get("kind", ""))]
		"improvements":
			return ["layer", str(item.get("layer", ""))]
		"beliefs":
			return ["belief_kind", str(item.get("kind", ""))]
		"terrain":
			return ["domain", str(item.get("domain", ""))]
	return ["", ""]


func _group_rank(g: Array) -> int:
	match str(g[0]):
		"":
			return 0
		"eras":
			return _eras.find(str(g[1]))
		"districts":
			return data.index_of("districts", str(g[1]))
		"special":
			return 1000
	return _word_rank(str(g[1]))


func _word_rank(w: String) -> int:
	# Fixed order for the small known sets, alphabetical for anything else.
	var known: Array[String] = ["land", "water", "sea", "air", "road", "bridge", "terraform", "bonus", "luxury", "strategic", "founder", "follower"]
	var i: int = known.find(w)
	return i if i >= 0 else 100   # then by the heading id (second sort key)


func _sort_cost(category: String, item: Dictionary) -> int:
	if category in ["units", "techs", "civics", "wonders", "buildings", "projects", "megaprojects", "districts"]:
		return GameData.int_of(item, "cost")
	return 0


# ---------------------------------------------------------------- eras

## Era of an object: its own "era", else the era of the technology or civic it needs.
func era_of(type_name: String, id: String) -> String:
	return str(_era_of.get(type_name + "/" + id, ""))


func _compute_era(type_name: String, item: Dictionary) -> String:
	if item.has("era"):
		return str(item["era"])
	for f: String in ["requires_tech", "requires_civic"]:
		if item.has(f):
			var req: Dictionary = data.find("techs" if f == "requires_tech" else "civics", str(item[f]))
			if req.has("era"):
				return str(req["era"])
	if type_name == "units" and item.get("requires_tech", "") == "" and not item.has("unique_to"):
		return _eras[0] if not _eras.is_empty() else ""
	return ""


# ---------------------------------------------------------------- references

## References from an object to others: Array of {field, links: [[type, id], ...]} in field order.
func links_from(type_name: String, id: String) -> Array:
	var item: Dictionary = data.find(type_name, id)
	var by_field: Dictionary = {}
	var order: PackedStringArray = []
	for key: String in item:
		if SKIP.has(key):
			continue
		var found: Array = []
		_collect(type_name, key, item[key], found, key)
		for f: Array in found:
			var field: String = f[2]
			if not by_field.has(field):
				by_field[field] = []
				order.append(field)
			var pair: Array = [f[0], f[1]]
			if not (by_field[field] as Array).has(pair) and not (f[0] == type_name and f[1] == id):
				(by_field[field] as Array).append(pair)
	var out: Array = []
	for field: String in order:
		if not (by_field[field] as Array).is_empty():
			out.append({"field": field, "links": by_field[field]})
	return out


## Objects that refer to this one: Array of {field, links: [[type, id], ...]}; the
## field is the referring field ("requires_tech" on a tech means "unlocks").
func links_to(type_name: String, id: String) -> Array:
	var by_field: Dictionary = {}
	var order: PackedStringArray = []
	for ref: Dictionary in _back.get(type_name + "/" + id, []):
		var field: String = ref["field"]
		if not by_field.has(field):
			by_field[field] = []
			order.append(field)
		var pair: Array = [ref["type"], ref["id"]]
		if not (by_field[field] as Array).has(pair):
			(by_field[field] as Array).append(pair)
	var out: Array = []
	for field: String in order:
		out.append({"field": field, "links": by_field[field]})
	return out


func _index() -> void:
	_back.clear()
	_era_of.clear()
	for t: String in data.type_names():
		for item: Dictionary in data.all(t):
			var oid: String = str(item["id"])
			var era: String = _compute_era(t, item)
			if not era.is_empty():
				_era_of[t + "/" + oid] = era
			for key: String in item:
				if SKIP.has(key):
					continue
				var found: Array = []
				_collect(t, key, item[key], found, key)
				for f: Array in found:
					if f[0] == t and f[1] == oid:
						continue
					var k: String = "%s/%s" % [f[0], f[1]]
					var list: Array = _back.get(k, [])
					list.append({"type": t, "id": oid, "field": f[2]})
					_back[k] = list
	# Units and buildings with no era of their own: the era of what they replace.
	for t: String in ["units", "buildings"]:
		for item: Dictionary in data.all(t):
			var k: String = t + "/" + str(item["id"])
			if not _era_of.has(k) and item.has("replaces"):
				var e: String = str(_era_of.get(t + "/" + str(item["replaces"]), ""))
				if not e.is_empty():
					_era_of[k] = e


## Walks a field value; appends [type, id, top-level field] for every id it names.
## A value takes the target type of its own key, or of the nearest key above it
## that has one (deposit.extract_tech: {"2": "mining"}).
func _collect(own_type: String, key: String, value: Variant, out: Array, top: String, inherited: String = "") -> void:
	var target: String = str(REFS.get(key, inherited))
	if target == "@self":
		target = own_type
	match typeof(value):
		TYPE_STRING:
			if not target.is_empty() and data.has_item(target, value):
				out.append([target, str(value), top])
		TYPE_ARRAY:
			for v: Variant in value:
				_collect(own_type, key, v, out, top, inherited)
		TYPE_DICTIONARY:
			var d: Dictionary = value
			if d.has("match") and d.has("id"):
				var mt: String = str(MATCH_TYPES.get(str(d["match"]), ""))
				if not mt.is_empty() and data.has_item(mt, str(d["id"])):
					out.append([mt, str(d["id"]), top])
			for k: Variant in d:
				var ks: String = str(k)
				# Dictionary keyed by ids: {scientist: 1} under "specialists".
				if not target.is_empty() and data.has_item(target, ks):
					out.append([target, ks, top])
				if SKIP.has(ks) or ks == "id":
					continue
				_collect(own_type, ks, d[k], out, top, target)


# ---------------------------------------------------------------- facts

## The plain fields of an object worth showing, as [[field, value], ...]: numbers,
## words and flags that are not references. Fields in FACT_ORDER come first.
func facts(type_name: String, id: String) -> Array:
	var item: Dictionary = data.find(type_name, id)
	var keys: Array = []
	for k: String in FACT_ORDER:
		if item.has(k):
			keys.append(k)
	for k: String in item:
		if not keys.has(k):
			keys.append(k)
	var out: Array = []
	for k: String in keys:
		if SKIP.has(k):
			continue
		var v: Variant = item[k]
		var t: int = typeof(v)
		if REFS.has(k) and t == TYPE_STRING:
			if k == "era":
				out.append([k, v])
			continue
		if t in [TYPE_INT, TYPE_FLOAT, TYPE_BOOL, TYPE_STRING]:
			out.append([k, v])
	if type_name in ["units", "buildings", "techs", "civics"] and not item.has("era"):
		var era: String = era_of(type_name, id)
		if not era.is_empty():
			out.push_front(["era", era])
	return out


# ---------------------------------------------------------------- concepts

## Concept articles (assets/config/pedia.yaml): [{id, name, text, see}, ...].
func concepts() -> Array:
	return data.config("pedia").get("concepts", []) as Array


func concept(id: String) -> Dictionary:
	for c: Dictionary in concepts():
		if str(c["id"]) == id:
			return c
	return {}


## Links of a concept's "see" list ("units/settlers"), the ones that exist.
func concept_links(id: String) -> Array:
	var out: Array = []
	for ref: String in concept(id).get("see", []):
		var parts: PackedStringArray = ref.split("/")
		if parts.size() == 2 and (data.has_item(parts[0], parts[1]) or (parts[0] == CONCEPTS and not concept(parts[1]).is_empty())):
			out.append([parts[0], parts[1]])
	return out


# ---------------------------------------------------------------- lookup

## Localized title of any entry, concepts included.
func title(type_name: String, id: String, lang: String) -> String:
	if type_name == CONCEPTS:
		return GameData.text_of(concept(id), "name", lang)
	return GameData.text_of(data.find(type_name, id), "name", lang)


func has_entry(type_name: String, id: String) -> bool:
	return not concept(id).is_empty() if type_name == CONCEPTS else data.has_item(type_name, id)


## Entries whose name (in lang or English) or id contains the text, by category order.
func search(text: String, lang: String) -> Array:
	var q: String = text.strip_edges().to_lower()
	if q.is_empty():
		return []
	var out: Array = []
	for c: String in categories():
		for e: Dictionary in entries(c):
			var tid: String = str(e["id"])
			var hay: String = "%s %s %s" % [title(e["type"], tid, lang), title(e["type"], tid, "en"), tid.replace("_", " ")]
			if hay.to_lower().contains(q):
				out.append({"type": e["type"], "id": tid, "group": ["category", c]})
	return out
