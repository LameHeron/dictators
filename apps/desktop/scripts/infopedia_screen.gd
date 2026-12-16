class_name InfopediaScreen
extends Control
## The Infopedia: every object of the game and how the rules work, browsable like
## an old encyclopedia. Categories on the left, the entries of the chosen one (or
## the search results) in the middle, the article on a parchment page on the right.
## Every name in an article is a link; Back / Forward walk the pages you read.
## The content comes from Infopedia (libs/gdcore/core/infopedia.gd), built from YAML.
##
## Keys: Esc or F1 closes, Alt+Left / Alt+Right or Backspace go back and forward,
## Up / Down step through the list, Cmd+F or / jumps to the search box.

signal closed

const INK := Color("#4a2c12")
const INK_LIGHT := Color("#7a5430")
const INK_HEAD := Color("#8a2c0c")
const LINK := Color("#1f3f8a")
const LINK_HOVER := Color("#b0300c")
const PIC: float = 112.0

## Section icons from assets/ui/icons for categories that have a fitting one.
const CAT_ICONS: Dictionary = {"techs": "techs", "civics": "civics", "governments": "government", "beliefs": "religion",
	"resources": "map_resources", "terrain": "map_terrain", "civilizations": "diplomacy", "concepts": "menu",
	"natural_wonders": "map_climate", "soils": "map_climate", "units": "turn_unit", "buildings": "cities",
	"wonders": "cities", "projects": "turn_tech", "megaprojects": "cities", "districts": "cities", "great_people": "turn_tech", "eras": "turn_hourglass"}

## The page read last, so the next opening continues there.
static var last_page: Array = []

var pedia: Infopedia
## Optional (type, id) -> String: a short status under the title, e.g. "Known".
var status_of: Callable = Callable()

var _category: String = ""
var _type: String = ""
var _id: String = ""
var _history: Array = []   # [[type, id], ...]
var _hpos: int = -1
var _list_ids: Array = []  # [[type, id], ...] in list order, for Up / Down
var _cats_box: VBoxContainer
var _list_box: VBoxContainer
var _list_scroll: ScrollContainer
var _page_box: VBoxContainer
var _page_scroll: ScrollContainer
var _search: LineEdit
var _back_btn: Button
var _fwd_btn: Button
var _built: bool = false


## Opens the Infopedia over parent on an entry (or where the reader left off).
static func open(parent: Node, type_name: String = "", id: String = "", status: Callable = Callable()) -> InfopediaScreen:
	var s := InfopediaScreen.new()
	s.name = "Infopedia"
	s.status_of = status
	parent.add_child(s)
	if type_name.is_empty() and last_page.size() == 2:
		type_name = str(last_page[0])
		id = str(last_page[1])
	s.navigate(type_name if not type_name.is_empty() else Infopedia.CONCEPTS, id)
	return s


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	if pedia == null:
		pedia = Infopedia.new(Data.data)
	_build()
	Data.language_changed.connect(_on_language)


func _on_language() -> void:
	_build()
	_show()


func close() -> void:
	closed.emit()
	queue_free()


# ---------------------------------------------------------------- navigation

## Shows an entry; with no id, the first entry of the category the type stands for.
func navigate(type_name: String, id: String = "", remember: bool = true) -> void:
	if id.is_empty() or not pedia.has_entry(type_name, id):
		var list: Array = pedia.entries(type_name)
		if list.is_empty():
			return
		id = str(list[0]["id"])
		type_name = str(list[0]["type"])
	_type = type_name
	_id = id
	_category = Infopedia.CONCEPTS if type_name == Infopedia.CONCEPTS else pedia.category_of(type_name, id)
	if remember:
		_history.resize(_hpos + 1)
		if _history.is_empty() or _history[-1] != [type_name, id]:
			_history.append([type_name, id])
		_hpos = _history.size() - 1
	last_page = [type_name, id]
	if is_node_ready():
		_show()


func go_back() -> void:
	if _hpos > 0:
		_hpos -= 1
		navigate(str(_history[_hpos][0]), str(_history[_hpos][1]), false)


func go_forward() -> void:
	if _hpos < _history.size() - 1:
		_hpos += 1
		navigate(str(_history[_hpos][0]), str(_history[_hpos][1]), false)


func _step(delta: int) -> void:
	var i: int = _list_ids.find([_type, _id])
	var j: int = clampi(i + delta, 0, _list_ids.size() - 1)
	if j != i and j >= 0:
		navigate(str(_list_ids[j][0]), str(_list_ids[j][1]))


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed:
		return
	var typing: bool = _search != null and _search.has_focus()
	var handled := true
	match key.keycode:
		KEY_ESCAPE, KEY_F1:
			close()
		KEY_LEFT when key.alt_pressed:
			go_back()
		KEY_RIGHT when key.alt_pressed:
			go_forward()
		KEY_BACKSPACE when not typing:
			go_back()
		KEY_UP when not typing:
			_step(-1)
		KEY_DOWN when not typing:
			_step(1)
		KEY_F when key.meta_pressed or key.ctrl_pressed:
			_search.grab_focus()
		KEY_SLASH when not typing:
			_search.grab_focus()
		_:
			handled = false
	if handled:
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- layout

func _build() -> void:
	UiKit.clear(self)
	_built = true
	var bg := ColorRect.new()
	bg.color = Color(UiKit.BG_DARK, 0.97)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	add_child(margin)
	var outer := PanelContainer.new()
	outer.theme_type_variation = "GoldPanel"
	margin.add_child(outer)
	var rows := UiKit.vbox(8)
	outer.add_child(rows)

	# Header: back / forward, title, search, close.
	var head := UiKit.hbox(8)
	rows.add_child(head)
	_back_btn = UiKit.button("◀", go_back)
	_back_btn.tooltip_text = Data.t("pedia_back_btn") + "  [Alt+←]"
	head.add_child(_back_btn)
	_fwd_btn = UiKit.button("▶", go_forward)
	_fwd_btn.tooltip_text = Data.t("pedia_forward_btn") + "  [Alt+→]"
	head.add_child(_fwd_btn)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	head.add_child(UiKit.title(Data.t("pedia_title")))
	var spacer2 := Control.new()
	spacer2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer2)
	_search = LineEdit.new()
	_search.placeholder_text = Data.t("pedia_search")
	_search.clear_button_enabled = true
	_search.custom_minimum_size.x = 240
	_search.text_changed.connect(func(_t: String) -> void:
		_fill_categories()
		_fill_list())
	_search.text_submitted.connect(func(_t: String) -> void:
		if not _list_ids.is_empty():
			navigate(str(_list_ids[0][0]), str(_list_ids[0][1])))
	head.add_child(_search)
	head.add_child(UiKit.button("✕  " + Data.t("tree_close"), close))

	# Body: categories | entries | article.
	var body := UiKit.hbox(8)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows.add_child(body)
	var vw: float = get_viewport_rect().size.x
	var cats_scroll := _column(body, clampf(vw * 0.15, 160.0, 220.0))
	_cats_box = UiKit.vbox(2)
	_cats_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cats_scroll.add_child(_cats_box)
	_list_scroll = _column(body, clampf(vw * 0.21, 210.0, 300.0))
	_list_box = UiKit.vbox(1)
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.add_child(_list_box)

	var page_frame := PanelContainer.new()
	page_frame.add_theme_stylebox_override("panel", _parchment_box())
	page_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(page_frame)
	_page_scroll = ScrollContainer.new()
	_page_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	page_frame.add_child(_page_scroll)
	var page_margin := MarginContainer.new()
	page_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right"]:
		page_margin.add_theme_constant_override("margin_" + side, 18)
	for side: String in ["top", "bottom"]:
		page_margin.add_theme_constant_override("margin_" + side, 12)
	_page_scroll.add_child(page_margin)
	_page_box = UiKit.vbox(8)
	_page_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page_margin.add_child(_page_box)

	var foot := UiKit.label(Data.t("pedia_keys"), 12, UiKit.MUTED)
	foot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(foot)


func _column(parent: Control, width: float) -> ScrollContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size.x = width
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(p)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	p.add_child(sc)
	return sc


func _parchment_box() -> StyleBox:
	var box := StyleBoxTexture.new()
	box.texture = load("res://assets/ui/frames/parchment.png") as Texture2D
	box.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	box.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	box.set_content_margin_all(6)
	return box


func _show() -> void:
	if not _built:
		return
	_back_btn.disabled = _hpos <= 0
	_fwd_btn.disabled = _hpos >= _history.size() - 1
	_fill_categories()
	_fill_list()
	_fill_page()


# ---------------------------------------------------------------- categories and list

func _fill_categories() -> void:
	UiKit.clear(_cats_box)
	for c: String in pedia.categories():
		var b := UiKit.button(category_title(c), func() -> void:
			_search.text = ""
			navigate(c))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.toggle_mode = true
		b.button_pressed = c == _category and _search.text.strip_edges().is_empty()
		b.focus_mode = Control.FOCUS_NONE
		if CAT_ICONS.has(c):
			b.icon = load("res://assets/ui/icons/%s.png" % CAT_ICONS[c]) as Texture2D
			b.add_theme_constant_override("icon_max_width", 20)
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_cats_box.add_child(b)


func _fill_list() -> void:
	UiKit.clear(_list_box)
	_list_ids.clear()
	var query: String = _search.text.strip_edges()
	var rows: Array = pedia.search(query, Data.language) if not query.is_empty() else pedia.entries(_category)
	if rows.is_empty():
		_list_box.add_child(UiKit.label(Data.t("pedia_no_results"), 13, UiKit.MUTED))
	var last_group: Array = []
	var current: Button = null
	for e: Dictionary in rows:
		var g: Array = e["group"]
		if g != last_group and not str(g[0]).is_empty():
			var h := UiKit.label(group_title(g), 12, UiKit.ACCENT)
			h.add_theme_constant_override("outline_size", 2)
			h.add_theme_color_override("font_outline_color", Color.BLACK)
			if not last_group.is_empty():
				var gap := Control.new()
				gap.custom_minimum_size.y = 4
				_list_box.add_child(gap)
			_list_box.add_child(h)
		last_group = g
		var t: String = e["type"]
		var oid: String = e["id"]
		var text: String = pedia.title(t, oid, Data.language)
		if status_of.is_valid() and not str(status_of.call(t, oid)).is_empty():
			text += "  ✓"
		var b := UiKit.button(text, func() -> void: navigate(t, oid))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.button_pressed = t == _type and oid == _id
		var ic: Texture2D = _icon(t, oid)
		if ic != null:
			b.icon = ic
			b.expand_icon = false
			b.add_theme_constant_override("icon_max_width", 22)
		_list_box.add_child(b)
		_list_ids.append([t, oid])
		if b.button_pressed:
			current = b
	if current != null:
		var target: Button = current
		(func() -> void:
			if is_instance_valid(target) and _list_scroll.is_ancestor_of(target):
				_list_scroll.ensure_control_visible(target)).call_deferred()


# ---------------------------------------------------------------- article

func _fill_page() -> void:
	UiKit.clear(_page_box)
	_page_scroll.scroll_vertical = 0
	if _type == Infopedia.CONCEPTS:
		_concept_page()
		return
	var item: Dictionary = pedia.data.find(_type, _id)
	if item.is_empty():
		return
	_header(item)
	var desc: String = UiKit.description(item)
	if not desc.is_empty():
		_paragraph(desc, 15, INK)
	_facts_block(item)
	_special_blocks(item)
	for g: Dictionary in pedia.links_from(_type, _id):
		if g["field"] == "era":
			continue   # already in the subtitle and the numbers
		_links_section(_rel_title(str(g["field"]), false), g["links"])
	for g: Dictionary in pedia.links_to(_type, _id):
		_links_section(_rel_title(str(g["field"]), true), g["links"])


func _header(item: Dictionary) -> void:
	var head := UiKit.hbox(14)
	_page_box.add_child(head)
	var pic: Texture2D = _picture(_type, _id)
	if pic != null:
		var frame := PanelContainer.new()
		frame.add_theme_stylebox_override("panel", UiKit.frame_box("parchment_frame", 6))
		frame.add_child(UiKit.icon_rect(pic, PIC))
		head.add_child(frame)
	var col := UiKit.vbox(4)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(col)
	col.add_child(_ink(Data.text(item), 28, INK_HEAD))
	var sub: PackedStringArray = [category_title(_category)]
	var era: String = pedia.era_of(_type, _id)
	if not era.is_empty() and _type != "eras":
		sub.append(Data.name_of("eras", era))
	col.add_child(_ink(" · ".join(sub), 14, INK_LIGHT))
	if status_of.is_valid():
		var st: String = str(status_of.call(_type, _id))
		if not st.is_empty():
			col.add_child(_ink("✓ " + st, 14, Color("#2f6a1a")))
	_rule()


func _concept_page() -> void:
	var c: Dictionary = pedia.concept(_id)
	var head := UiKit.hbox(12)
	_page_box.add_child(head)
	head.add_child(UiKit.icon_rect(load("res://assets/ui/icons/menu.png") as Texture2D, 48))
	head.add_child(_ink(GameData.text_of(c, "name", Data.language), 28, INK_HEAD))
	_rule()
	for para: String in GameData.text_of(c, "text", Data.language).split("\n", false):
		_paragraph(para, 15, INK)
	_links_section(Data.t("pedia_see_also"), pedia.concept_links(_id))


func _facts_block(item: Dictionary) -> void:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 2)
	for f: Array in pedia.facts(_type, _id):
		var field: String = f[0]
		var label: String = _string_or_empty("pedia_f_" + field)
		var value: String = _fact_value(field, f[1])
		if label.is_empty() or value.is_empty():
			continue
		grid.add_child(_ink(label, 14, INK_LIGHT))
		grid.add_child(_ink(value, 14, INK))
	if _type == "civilizations" and item.has("leader"):
		grid.add_child(_ink(Data.t("pedia_f_leader"), 14, INK_LIGHT))
		grid.add_child(_ink(GameData.text_of(item, "leader", Data.language), 14, INK))
	if grid.get_child_count() > 0:
		_heading(Data.t("pedia_facts"))
		_page_box.add_child(grid)


## Fields with a shape of their own: yields, effects, abilities, where it stands...
func _special_blocks(item: Dictionary) -> void:
	for field: String in ["yields", "bonus", "neighbor_yields", "neighbor_bonus", "discover"]:
		if item.has(field) and item[field] is Dictionary and not (item[field] as Dictionary).is_empty():
			var d: Dictionary = item[field]
			if _is_yields(d):
				_yield_row(_string_or("pedia_y_" + field, field), d)
			else:
				# Per-terrain bonus of an improvement: {grassland: {trade: 1}}.
				_heading(_string_or("pedia_y_" + field, field))
				for k: String in d:
					if d[k] is Dictionary:
						_yield_row(Data.name_of("terrain", k) if pedia.data.has_item("terrain", k) else k, d[k], false)
	var lines: PackedStringArray = []
	for e: Dictionary in item.get("effects", []):
		lines.append("• " + UiKit.effect_text(e))
	if not lines.is_empty():
		_heading(Data.t("pedia_effects"))
		_paragraph("\n".join(lines), 14, INK)
	lines.clear()
	for e: Dictionary in item.get("effects_powered", []):
		lines.append("• " + UiKit.effect_text(e))
	if not lines.is_empty():
		_heading(Data.t("pedia_effects_powered"))
		_paragraph("\n".join(lines), 14, INK)
	lines.clear()
	for a: String in item.get("abilities", []):
		lines.append("• " + _string_or("pedia_ab_" + a, a.replace("_", " ")))
	if not lines.is_empty():
		_heading(Data.t("pedia_abilities"))
		_paragraph("\n".join(lines), 14, INK)
	if item.get("ability", null) is Dictionary:
		var ab: Dictionary = item["ability"]
		_heading(Data.t("pedia_abilities"))
		_paragraph("%s — %s" % [Data.text(ab), GameData.text_of(ab, "description", Data.language)], 14, INK)
	if item.get("tile", null) is Dictionary:
		_heading(Data.t("pedia_where"))
		_paragraph(UiKit.tile_rule_text(item["tile"]), 14, INK)
	if item.has("adjacency"):
		lines.clear()
		for a: Dictionary in item["adjacency"]:
			lines.append("• " + _adjacency_text(a))
		_heading(Data.t("pedia_adjacency"))
		_paragraph("\n".join(lines), 14, INK)
	if item.get("climate", null) is Dictionary:
		var cl: String = _climate_text(item["climate"])
		if not cl.is_empty():
			_heading(Data.t("pedia_climate"))
			_paragraph(cl, 14, INK)
	if item.get("card", null) is Dictionary:
		var card: Dictionary = item["card"]
		_heading(Data.t("pedia_card", [Data.text(card), Data.t("pol_slot_" + str(card.get("slot", "")))]))
		lines.clear()
		for ce: Dictionary in card.get("effects", []):
			lines.append("• " + UiKit.effect_text(ce))
		_paragraph("\n".join(lines), 14, INK)
	if item.get("policy_slots", null) is Dictionary and not (item["policy_slots"] as Dictionary).is_empty():
		lines.clear()
		for k: String in item["policy_slots"]:
			lines.append("• %s × %d" % [Data.t("pol_slot_" + k), int(item["policy_slots"][k])])
		_heading(Data.t("pol_title"))
		_paragraph("\n".join(lines), 14, INK)
	if item.get("megaproject", null) is Dictionary:
		_heading(Data.t("mega_word"))
		_paragraph(Data.t("mega_sites", [CityScreen.mega_sites_text(item)]), 14, INK)
	if item.get("survey", null) is Dictionary:
		_heading(Data.t("pedia_f_survey"))
		_paragraph(Data.t("pedia_survey", [Data.t("pedia_depth_%d" % clampi(int(item["survey"].get("depth", 1)), 0, 3)), int(item["survey"].get("radius", 1))]), 14, INK)
	if item.get("deposit", null) is Dictionary:
		_heading(Data.t("pedia_deposit"))
		_paragraph(_deposit_text(item["deposit"]), 14, INK)
	for yt: Dictionary in item.get("yields_tech", []):
		_yield_row(Data.t("pedia_with_tech", [Data.name_of("techs", str(yt.get("tech", "")))]), yt.get("yields", {}))
	if item.has("city_names"):
		var names: Array = item["city_names"]
		var shown: PackedStringArray = []
		for n: Variant in names.slice(0, 8):
			shown.append(GameData.text_of({"n": n}, "n", Data.language))
		_heading(Data.t("pedia_cities"))
		_paragraph(", ".join(shown) + ("…" if names.size() > 8 else ""), 14, INK)


func _links_section(title_text: String, links: Array) -> void:
	if links.is_empty():
		return
	_heading(title_text)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 2)
	_page_box.add_child(flow)
	for l: Array in links:
		flow.add_child(_link(str(l[0]), str(l[1])))


func _link(t: String, oid: String) -> Button:
	var b := Button.new()
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.text = pedia.title(t, oid, Data.language)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = category_title(t if t == Infopedia.CONCEPTS else pedia.category_of(t, oid))
	for s: String in ["font_color", "font_focus_color"]:
		b.add_theme_color_override(s, LINK)
	for s: String in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(s, LINK_HOVER)
	b.add_theme_font_size_override("font_size", 14)
	var ic: Texture2D = _icon(t, oid)
	if ic != null:
		b.icon = ic
		b.expand_icon = false
		b.add_theme_constant_override("icon_max_width", 20)
	b.pressed.connect(func() -> void: navigate(t, oid))
	return b


func _yield_row(title_text: String, yields: Dictionary, as_heading: bool = true) -> void:
	var row := UiKit.hbox(8)
	row.add_child(_ink(title_text + ":", 14, INK_HEAD if as_heading else INK_LIGHT))
	for y: String in UiKit.YIELD_ORDER:
		if not yields.has(y) or int(yields[y]) == 0:
			continue
		var chip := UiKit.hbox(2)
		chip.add_child(UiKit.icon_rect(UiKit.yield_icon(y), 18))
		chip.add_child(_ink("%+d %s" % [int(yields[y]), Data.t("yield_" + y).to_lower()], 14, INK))
		row.add_child(chip)
	_page_box.add_child(row)


func _heading(text: String) -> void:
	var l := _ink(text, 16, INK_HEAD)
	l.add_theme_constant_override("outline_size", 0)
	var gap := Control.new()
	gap.custom_minimum_size.y = 2
	_page_box.add_child(gap)
	_page_box.add_child(l)


func _paragraph(text: String, size: int, color: Color) -> void:
	var l := _ink(text, size, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = 200
	_page_box.add_child(l)


func _rule() -> void:
	var r := ColorRect.new()
	r.color = Color(INK_LIGHT, 0.6)
	r.custom_minimum_size.y = 2
	_page_box.add_child(r)


func _ink(text: String, size: int, color: Color) -> Label:
	var l := UiKit.label(text, size, color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0))
	l.add_theme_constant_override("outline_size", 0)
	return l


# ---------------------------------------------------------------- text helpers

func category_title(c: String) -> String:
	return _string_or("pedia_" + c, c.capitalize())


func group_title(g: Array) -> String:
	var kind: String = g[0]
	var v: String = g[1]
	match kind:
		"eras":
			return Data.name_of("eras", v)
		"districts":
			return Data.name_of("districts", v)
		"res_kind":
			return Data.t("res_kind_" + v)
		"category":
			return category_title(v)
		"special":
			return Data.t("pedia_special_units")
	return _string_or("pedia_v_" + v, v.capitalize())


func _rel_title(field: String, back: bool) -> String:
	if back:
		return _string_or("pedia_back_" + field, Data.t("pedia_back_any"))
	var s: String = _string_or_empty("pedia_rel_" + field)
	return s if not s.is_empty() else _string_or("pedia_f_" + field, field.capitalize())


func _fact_value(field: String, v: Variant) -> String:
	match typeof(v):
		TYPE_BOOL:
			return "✓" if v else ""
		TYPE_STRING:
			if field == "era":
				return Data.name_of("eras", v)
			if field == "type" and pedia.data.has_item("specialists", v):
				return Data.name_of("specialists", v)
			if field == "kind" and _type == "resources":
				return Data.t("res_kind_" + str(v))
			return _string_or("pedia_v_" + str(v), str(v))
		TYPE_INT, TYPE_FLOAT:
			var n: int = int(v)
			match field:
				"cost":
					# Units bought with faith only show their faith price.
					return "" if _type == "units" and pedia.data.find(_type, _id).has("faith_cost") else str(n)
				"move_cost":
					return str(n) if _type == "terrain" else ""
				"defense":
					return ("+%d%%" % n) if _type == "terrain" else str(n)
				"max_rate", "emissions_pct":
					return "%d%%" % n
				"start_year":
					return UiKit.year_text(n)
				"frequency":
					return ""
			if typeof(v) == TYPE_FLOAT and absf(float(v) - float(n)) > 0.001:
				return "%.1f" % float(v)
			return str(n)
	return ""


func _adjacency_text(a: Dictionary) -> String:
	var amount: int = int(a.get("amount", 1))
	var y: String = Data.t("yield_" + str(a.get("yield", "")))
	var what: String
	var m: String = str(a.get("match", ""))
	var target: String = str(Infopedia.MATCH_TYPES.get(m, ""))
	if not target.is_empty() and a.has("id"):
		what = pedia.title(target, str(a["id"]), Data.language)
	else:
		what = _string_or("pedia_adj_" + m, m.replace("_", " "))
	var per: int = int(a.get("per", 1))
	return Data.t("pedia_adj_per", [amount, y, per, what]) if per > 1 else Data.t("pedia_adj_each", [amount, y, what])


func _climate_text(c: Dictionary) -> String:
	var parts: PackedStringArray = []
	if c.get("temp", null) is Array and (c["temp"] as Array).size() == 2:
		parts.append(Data.t("pedia_temp", [int(c["temp"][0]), int(c["temp"][1])]))
	if c.get("humidity", null) is Array and (c["humidity"] as Array).size() == 2:
		parts.append(Data.t("pedia_humidity", [int(c["humidity"][0]), int(c["humidity"][1])]))
	return "; ".join(parts)


func _deposit_text(d: Dictionary) -> String:
	var parts: PackedStringArray = []
	parts.append(Data.t("pedia_renewable") if bool(d.get("renewable", false)) else Data.t("pedia_exhaustible"))
	var depth: Dictionary = d.get("depth", {})
	if not depth.is_empty():
		var lo: int = int(depth.get("min", 0))
		var hi: int = int(depth.get("max", 0))
		var words: PackedStringArray = []
		for i: int in range(lo, hi + 1):
			words.append(Data.t("pedia_depth_%d" % i))
		parts.append(Data.t("pedia_depth", [", ".join(words)]))
	if d.get("amount", null) is Dictionary:
		parts.append(Data.t("pedia_amount", [int(d["amount"].get("min", 0)), int(d["amount"].get("max", 0))]))
	if int(d.get("needs_quarry", 0)) > 0:
		parts.append(Data.t("pedia_needs_quarry", [Data.t("pedia_depth_%d" % int(d["needs_quarry"]))]))
	return "; ".join(parts)


func _is_yields(d: Dictionary) -> bool:
	for k: Variant in d:
		if not UiKit.YIELD_ORDER.has(str(k)):
			return false
	return true


func _string_or_empty(key: String) -> String:
	var s: String = Data.t(key)
	return "" if s == key else s


func _string_or(key: String, fallback: String) -> String:
	var s: String = _string_or_empty(key)
	return s if not s.is_empty() else fallback


func _icon(t: String, oid: String) -> Texture2D:
	if t == Infopedia.CONCEPTS:
		return null
	return UiKit.object_icon(t, oid)


func _picture(t: String, oid: String) -> Texture2D:
	if t == "civilizations":
		var leader: Texture2D = SpriteBank.get_texture("civilizations", oid, "leader")
		if leader != null:
			return leader
	var sprite: Texture2D = SpriteBank.get_texture(t, oid, "sprite")
	return sprite if sprite != null else UiKit.object_icon(t, oid)
