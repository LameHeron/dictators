class_name TreeView
extends Control
## A dependency graph laid out automatically in columns by depth (techs, civics).
## items: [ { id, name, requires: [ids], state: known|current|available|locked,
##            cost, tooltip } ]. Emits item_pressed(id) when a node is clicked.

signal item_pressed(id: String)

const NODE_W: float = 180.0
const NODE_H: float = 40.0
const COL_GAP: float = 46.0
const ROW_GAP: float = 10.0
const COLORS: Dictionary = {
	"known": Color("#2f6b3a"), "current": Color("#b08a20"),
	"available": Color("#2c3568"), "locked": Color("#1a1d30"),
}

var items: Array[Dictionary] = []
var _pos: Dictionary = {}   # id -> Vector2 (top-left)


func _ready() -> void:
	_layout()


func _layout() -> void:
	_clear_children()
	var depth: Dictionary = {}
	var by_id: Dictionary = {}
	for it: Dictionary in items:
		by_id[it["id"]] = it
	for it2: Dictionary in items:
		_depth_of(it2["id"], by_id, depth)
	var columns: Dictionary = {}
	for it3: Dictionary in items:
		var d: int = depth[it3["id"]]
		var list: Array = columns.get(d, [])
		list.append(it3["id"])
		columns[d] = list
	var max_rows := 0
	var max_col := 0
	for d2: int in columns:
		var list2: Array = columns[d2]
		# Order a column by the average row of prerequisites to reduce crossings.
		if d2 > 0:
			list2.sort_custom(func(a: String, b: String) -> bool: return _avg_row(a, by_id) < _avg_row(b, by_id))
		for i: int in list2.size():
			_pos[list2[i]] = Vector2(float(d2) * (NODE_W + COL_GAP) + 8.0, float(i) * (NODE_H + ROW_GAP) + 8.0)
		max_rows = maxi(max_rows, list2.size())
		max_col = maxi(max_col, d2)
	custom_minimum_size = Vector2(float(max_col + 1) * (NODE_W + COL_GAP) + 16.0, float(max_rows) * (NODE_H + ROW_GAP) + 16.0)
	for it4: Dictionary in items:
		var b := Button.new()
		b.text = str(it4["name"])
		b.tooltip_text = str(it4.get("tooltip", ""))
		b.position = _pos[it4["id"]]
		b.size = Vector2(NODE_W, NODE_H)
		b.clip_text = true
		var sb := StyleBoxFlat.new()
		sb.bg_color = COLORS.get(it4["state"], COLORS["locked"])
		sb.border_color = Color("#8b9bd6") if it4["state"] != "current" else Color("#ffd86b")
		sb.set_border_width_all(2 if it4["state"] == "current" else 1)
		b.add_theme_stylebox_override("normal", sb)
		var hover: StyleBoxFlat = sb.duplicate()
		hover.bg_color = sb.bg_color.lightened(0.2)
		b.add_theme_stylebox_override("hover", hover)
		b.add_theme_color_override("font_color", Color("#8890a8") if it4["state"] == "locked" else Color.WHITE)
		var tex: Variant = it4.get("icon")
		if tex is Texture2D:
			b.icon = tex
			b.expand_icon = true
			b.add_theme_constant_override("icon_max_width", 30)
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var prog: float = float(it4.get("progress", -1.0))
		if prog >= 0.0:
			var bar := ColorRect.new()
			bar.color = Color("#ffd86b")
			bar.position = Vector2(4, NODE_H - 5)
			bar.size = Vector2((NODE_W - 8) * clampf(prog, 0.0, 1.0), 3)
			bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
			b.add_child(bar)
		var id: String = it4["id"]
		b.pressed.connect(func() -> void: item_pressed.emit(id))
		add_child(b)
	queue_redraw()


func _clear_children() -> void:
	for c: Node in get_children():
		remove_child(c)
		c.queue_free()


func _depth_of(id: String, by_id: Dictionary, depth: Dictionary) -> int:
	if depth.has(id):
		return depth[id]
	depth[id] = 0
	var d := 0
	var it: Dictionary = by_id.get(id, {})
	for r: String in it.get("requires", []):
		if by_id.has(r):
			d = maxi(d, _depth_of(r, by_id, depth) + 1)
	depth[id] = d
	return d


func _avg_row(id: String, by_id: Dictionary) -> float:
	var reqs: Array = (by_id[id] as Dictionary).get("requires", [])
	if reqs.is_empty():
		return 0.0
	var s := 0.0
	for r: String in reqs:
		s += (_pos.get(r, Vector2.ZERO) as Vector2).y
	return s / float(reqs.size())


func _draw() -> void:
	for it: Dictionary in items:
		var to: Vector2 = _pos.get(it["id"], Vector2.ZERO) + Vector2(0, NODE_H / 2.0)
		for r: String in it.get("requires", []):
			if not _pos.has(r):
				continue
			var from: Vector2 = (_pos[r] as Vector2) + Vector2(NODE_W, NODE_H / 2.0)
			var mid: float = (from.x + to.x) / 2.0
			var col := Color(0.55, 0.6, 0.8, 0.6)
			draw_polyline(PackedVector2Array([from, Vector2(mid, from.y), Vector2(mid, to.y), to]), col, 1.5)


## Scrolls a parent ScrollContainer so the node of an id sits in view.
func scroll_to(scroll: ScrollContainer, id: String) -> void:
	if not _pos.has(id):
		return
	var p: Vector2 = _pos[id]
	scroll.scroll_horizontal = int(maxf(0.0, p.x - scroll.size.x * 0.3))
	scroll.scroll_vertical = int(maxf(0.0, p.y - scroll.size.y * 0.3))
