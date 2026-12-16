class_name TreeScreen
extends Control
## Full-screen research and civics screen in the spirit of an advisor's chart:
## a parchment board split into era pages, cards with the icon of the item and of
## everything it unlocks, curved arrows between prerequisites, the route to a
## hovered goal highlighted, and an advisor with a recommendation.

const CARD := Vector2(236, 76)
const COL_GAP: float = 70.0
const ROW_GAP: float = 16.0
const PAD := Vector2(28, 12)
const HEADER: float = 44.0
const CORNER: float = 10.0
const INK := Color("#5a3418")
const INK_LIGHT := Color("#8a5a30")
const GOLD := Color("#d89a20")
const UNLOCK_TYPES: Array[String] = ["units", "buildings", "districts", "governments", "improvements", "resources"]

var game: GameScreen
var kind: String = "techs"   # "techs" or "civics"

var _world: World
var _player: Player
var _board: Control
var _scroll: ScrollContainer
var _pos: Dictionary = {}       # id -> Vector2 (card top-left on the board)
var _cards: Dictionary = {}     # id -> Button
var _page: Array[String] = []
var _blocks: Array = []         # [era id, x start, width] for the era bands
var _hover_path: Array[String] = []
var _path_label: Label
var _advisor_box: VBoxContainer
var _science: int = 1
var _unlocks: Dictionary = {}   # tech id -> [[type, id], ...]


func _ready() -> void:
	_world = game.world
	_player = _world.player(game.human)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_science = maxi(1, _science_per_turn())
	_build_unlocks()
	_build()


func _science_per_turn() -> int:
	var total := 0
	var effect_key: String = "science" if kind == "techs" else "culture"
	for c: City in _world.cities_of(game.human):
		total += int(Economy.compute(_world, c)["totals"][effect_key])
	return total


func _build_unlocks() -> void:
	_unlocks.clear()
	if kind != "techs":
		return
	for type_name: String in UNLOCK_TYPES:
		for item: Dictionary in _world.data.all(type_name):
			var req: String = str(item.get("requires_tech", ""))
			if req.is_empty():
				continue
			var list: Array = _unlocks.get(req, [])
			list.append([type_name, item["id"]])
			_unlocks[req] = list


# ---------------------------------------------------------------- layout

func _build() -> void:
	UiKit.clear(self)
	_cards.clear()
	_pos.clear()
	var bg := ColorRect.new()
	bg.color = Color("#2a1e12")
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

	# Header: title ribbon, tabs, close.
	var head := UiKit.hbox(10)
	rows.add_child(head)
	head.add_child(UiKit.title(Data.t("adv_science") if kind == "techs" else Data.t("adv_culture")))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	for k: String in ["techs", "civics"]:
		var tab: Button = UiKit.primary(Data.t("hud_" + k), func() -> void: _switch(k)) if k == kind else UiKit.button(Data.t("hud_" + k), func() -> void: _switch(k))
		tab.icon = load("res://assets/ui/icons/%s.png" % k) as Texture2D
		head.add_child(tab)
	head.add_child(UiKit.button("✕  " + Data.t("tree_close"), game.close_dialogs))

	# Body: parchment board and the advisor column.
	var body := UiKit.hbox(10)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows.add_child(body)
	var board_frame := PanelContainer.new()
	board_frame.add_theme_stylebox_override("panel", _parchment_box())
	board_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(board_frame)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	board_frame.add_child(_scroll)
	_board = Control.new()
	_board.draw.connect(_draw_links)
	_scroll.add_child(_board)
	var side := UiKit.vbox(10)
	side.custom_minimum_size.x = clampf(get_viewport_rect().size.x * 0.2, 230.0, 320.0)
	body.add_child(side)
	_advisor_box = side
	_fill_advisor()

	# Footer: the hovered route.
	var foot := UiKit.hbox(12)
	foot.alignment = BoxContainer.ALIGNMENT_CENTER
	rows.add_child(foot)
	_path_label = UiKit.label(Data.t("tree_hint_short"), 14, UiKit.ACCENT)
	foot.add_child(_path_label)

	_layout_page()


func _parchment_box() -> StyleBox:
	var tex: Texture2D = load("res://assets/ui/frames/parchment.png") as Texture2D
	var box := StyleBoxTexture.new()
	box.texture = tex
	box.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	box.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	box.set_content_margin_all(6)
	return box


func _switch(k: String) -> void:
	kind = k
	_science = maxi(1, _science_per_turn())
	_build_unlocks()
	_build()


## The whole tree on one board. Each era is a block of columns (prerequisite
## depth inside the era); rows follow the average row of prerequisites so arrows
## cross less. Eras are drawn as bands with their name at the top.
func _layout_page() -> void:
	_page.clear()
	_blocks.clear()
	var items: Dictionary = {}
	var era_of: Dictionary = {}
	for it: Dictionary in _world.data.all(kind):
		_page.append(it["id"])
		items[it["id"]] = it
		era_of[it["id"]] = str(it.get("era", ""))
	var eras: Array[String] = _world.era_ids()
	eras.append("")
	var col_offset := 0
	var max_rows := 0
	var row_of: Dictionary = {}
	for era: String in eras:
		var era_items: Dictionary = {}
		for id: String in _page:
			if era_of[id] == era:
				era_items[id] = items[id]
		if era_items.is_empty():
			continue
		var depth: Dictionary = {}
		for id2: String in era_items:
			_depth(id2, era_items, depth)
		var columns: Dictionary = {}
		var era_cols := 0
		for id3: String in era_items:
			var d: int = depth[id3]
			var col: Array = columns.get(d, [])
			col.append(id3)
			columns[d] = col
			era_cols = maxi(era_cols, d + 1)
		for d2: int in era_cols:
			var col2: Array = columns.get(d2, [])
			col2.sort_custom(func(a: String, b: String) -> bool: return _avg_row(a, items, row_of) < _avg_row(b, items, row_of))
			for i: int in col2.size():
				row_of[col2[i]] = float(i)
				_pos[col2[i]] = PAD + Vector2(float(col_offset + d2) * (CARD.x + COL_GAP), HEADER + float(i) * (CARD.y + ROW_GAP))
			max_rows = maxi(max_rows, col2.size())
		var x0: float = PAD.x + float(col_offset) * (CARD.x + COL_GAP) - COL_GAP / 2.0
		_blocks.append([era, x0, float(era_cols) * (CARD.x + COL_GAP)])
		col_offset += era_cols
	_board.custom_minimum_size = PAD * 2.0 + Vector2(float(col_offset) * (CARD.x + COL_GAP) - COL_GAP, HEADER + float(max_rows) * (CARD.y + ROW_GAP))
	for id4: String in _page:
		var card: Button = _make_card(id4, items[id4])
		card.position = _pos[id4]
		card.size = CARD
		_board.add_child(card)
		_cards[id4] = card
	_board.queue_redraw()
	_scroll_to_focus.call_deferred()


## Scrolls so the current research (or the first available item) is in view.
func _scroll_to_focus() -> void:
	var focus: String = _player.research if kind == "techs" else _player.civic
	if focus.is_empty():
		for id: String in _page:
			if _state(id) == "available":
				focus = id
				break
	if _pos.has(focus):
		var p: Vector2 = _pos[focus]
		_scroll.scroll_horizontal = int(maxf(0.0, p.x - _scroll.size.x * 0.35))
		_scroll.scroll_vertical = int(maxf(0.0, p.y - _scroll.size.y * 0.35))


func _depth(id: String, items: Dictionary, depth: Dictionary) -> int:
	if depth.has(id):
		return depth[id]
	depth[id] = 0
	var d := 0
	for r: String in (items[id] as Dictionary).get("requires", []):
		if items.has(r):
			d = maxi(d, _depth(r, items, depth) + 1)
	depth[id] = d
	return d


func _avg_row(id: String, items: Dictionary, row_of: Dictionary) -> float:
	var sum := 0.0
	var n := 0
	for r: String in (items[id] as Dictionary).get("requires", []):
		if row_of.has(r):
			sum += float(row_of[r])
			n += 1
	return sum / float(n) if n > 0 else 999.0


# ---------------------------------------------------------------- cards

func _state(id: String) -> String:
	var known: bool = _player.knows(id) if kind == "techs" else _player.civics.has(id)
	if known:
		return "known"
	var current: String = _player.research if kind == "techs" else _player.civic
	if id == current:
		return "current"
	var avail: bool = _world.can_research(game.human, id) if kind == "techs" else _world.can_adopt_civic(game.human, id)
	return "available" if avail else "locked"


func _cost(id: String) -> int:
	return _world.tech_cost(id, _world.current) if kind == "techs" else _world.civic_cost(id)


func _turns(id: String) -> int:
	var progress: int = 0
	if _state(id) == "current":
		progress = _player.research_progress if kind == "techs" else _player.civic_progress
	return ceili(float(maxi(0, _cost(id) - progress)) / float(_science))


func _make_card(id: String, item: Dictionary) -> Button:
	var state: String = _state(id)
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	for s: String in ["normal", "hover", "pressed", "disabled"]:
		b.add_theme_stylebox_override(s, UiKit.frame_box("node_" + state if state != "available" else "node_available", 4))
	b.add_theme_stylebox_override("hover", UiKit.frame_box("node_path", 4))
	b.tooltip_text = _tooltip(id, item) + "\n" + Data.t("pedia_hint_rmb")
	b.gui_input.connect(func(ev: InputEvent) -> void:
		var mb := ev as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			game.open_pedia(kind, id)
			b.accept_event())
	var box := UiKit.vbox(2)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 6
	box.offset_top = 4
	box.offset_right = -6
	box.offset_bottom = -4
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(box)
	var top := UiKit.hbox(4)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(top)
	var name := UiKit.label(Data.text(item), 13, INK if state != "locked" else Color("#7a6a50"))
	name.clip_text = true
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(name)
	var note: String = "✓" if state == "known" else Data.t("tree_turns", [_turns(id)])
	top.add_child(UiKit.label(note, 12, Color("#3a6a20") if state == "known" else INK_LIGHT))
	var icons := UiKit.hbox(3)
	icons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(icons)
	var main := UiKit.icon_rect(UiKit.object_icon(kind, id), 40)
	if state == "locked":
		main.modulate = Color(1, 1, 1, 0.55)
	icons.add_child(main)
	var shown := 0
	for u: Array in _unlocks.get(id, []):
		if shown >= 5:
			break
		var ic := UiKit.icon_rect(UiKit.object_icon(str(u[0]), str(u[1])), 28)
		ic.tooltip_text = Data.name_of(str(u[0]), str(u[1])) + "\n" + Data.t("pedia_hint_rmb")
		ic.mouse_filter = Control.MOUSE_FILTER_STOP
		var ut: String = str(u[0])
		var uid: String = str(u[1])
		ic.gui_input.connect(func(ev: InputEvent) -> void:
			var mb := ev as InputEventMouseButton
			if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
				game.open_pedia(ut, uid)
				ic.accept_event())
		if state == "locked":
			ic.modulate = Color(1, 1, 1, 0.55)
		icons.add_child(ic)
		shown += 1
	if kind == "civics":
		var chips := UiKit.label(Dialogs._effects_line(item), 11, INK_LIGHT)
		chips.clip_text = true
		chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icons.add_child(chips)
	if state == "current":
		var progress: int = _player.research_progress if kind == "techs" else _player.civic_progress
		var bar := ColorRect.new()
		bar.color = Color("#c07a10")
		bar.position = Vector2(4, CARD.y - 7)
		bar.size = Vector2((CARD.x - 8) * clampf(float(progress) / float(maxi(1, _cost(id))), 0.0, 1.0), 3)
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(bar)
	b.mouse_entered.connect(func() -> void: _hover(id))
	b.mouse_exited.connect(func() -> void: _hover(""))
	b.pressed.connect(func() -> void: _pick(id))
	return b


func _tooltip(id: String, item: Dictionary) -> String:
	var lines: PackedStringArray = [Data.text(item), Data.t("tree_cost", [_cost(id)])]
	var desc: String = UiKit.description(item)
	if not desc.is_empty():
		lines.append(desc)
	var reqs: PackedStringArray = []
	for r: String in item.get("requires", []):
		reqs.append(Data.name_of(kind, r))
	if not reqs.is_empty():
		lines.append(Data.t("tree_requires", [", ".join(reqs)]))
	var names: PackedStringArray = []
	for u: Array in _unlocks.get(id, []):
		names.append(Data.name_of(str(u[0]), str(u[1])))
	if not names.is_empty():
		lines.append(Data.t("tree_unlocks", [", ".join(names)]))
	for e: Dictionary in item.get("effects", []):
		lines.append("• " + UiKit.effect_text(e))
	return "\n".join(lines)


func _path(id: String) -> Array[String]:
	return _world.tech_path(game.human, id) if kind == "techs" else _world.civic_path(game.human, id)


func _hover(id: String) -> void:
	_hover_path = _path(id) if not id.is_empty() else ([] as Array[String])
	for cid: String in _cards:
		var card: Button = _cards[cid]
		var on_path: bool = _hover_path.has(cid) and _state(cid) != "current"
		card.add_theme_stylebox_override("normal", UiKit.frame_box("node_path" if on_path else ("node_" + _state(cid)), 4))
	if _hover_path.is_empty() or id.is_empty():
		_path_label.text = Data.t("tree_hint_short")
	else:
		var turns := 0
		for t: String in _hover_path:
			turns += _turns(t)
		_path_label.text = Data.t("tree_path", [_hover_path.size(), turns])
	_board.queue_redraw()


func _pick(id: String) -> void:
	var ok: bool
	if kind == "techs":
		ok = _world.cmd.set_research(game.human, id) or _world.cmd.set_research_goal(game.human, id)
	else:
		ok = _world.cmd.set_civic(game.human, id)
	if ok:
		Sfx.play("unit_select")
		_build()
	else:
		Sfx.play("error")


# ---------------------------------------------------------------- arrows

func _draw_links() -> void:
	var font: Font = ThemeDB.fallback_font
	var h: float = _board.custom_minimum_size.y
	# Era bands: alternate shading, a divider and the era name at the top.
	for i: int in _blocks.size():
		var blk: Array = _blocks[i]
		var x0: float = blk[1]
		var w: float = blk[2]
		if i % 2 == 1:
			_board.draw_rect(Rect2(x0, 0, w, h), Color(0.45, 0.3, 0.1, 0.07))
		if i > 0:
			_board.draw_line(Vector2(x0, 4), Vector2(x0, h - 4), Color(INK, 0.35), 2.0)
		var title: String = Data.name_of("eras", str(blk[0])) if not str(blk[0]).is_empty() else Data.t("hud_civics")
		_board.draw_string(font, Vector2(x0 + 14, PAD.y + 22), title.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(INK, 0.85))
		_board.draw_line(Vector2(x0 + 14, PAD.y + 30), Vector2(x0 + w - 24, PAD.y + 30), Color(INK, 0.3), 1.0)
	var items: Dictionary = {}
	for it: Dictionary in _world.data.all(kind):
		items[it["id"]] = it
	# Plain arrows first, the highlighted route on top.
	for pass_lit: bool in [false, true]:
		for id: String in _page:
			var to: Vector2 = (_pos[id] as Vector2) + Vector2(0, CARD.y / 2.0)
			for r: String in (items[id] as Dictionary).get("requires", []):
				if not _pos.has(r):
					continue
				var lit: bool = _hover_path.has(id) and _hover_path.has(r)
				if lit != pass_lit:
					continue
				var from: Vector2 = (_pos[r] as Vector2) + Vector2(CARD.x, CARD.y / 2.0)
				_elbow(from, to, GOLD if lit else INK, 4.0 if lit else 2.5)


## An arrow made of horizontal and vertical segments with rounded bends. The
## vertical run sits in the gap just before the target column.
func _elbow(a: Vector2, b: Vector2, col: Color, width: float) -> void:
	# Stagger lanes by target row so neighbouring arrows stay apart.
	var row: int = int(roundf((b.y - PAD.y - HEADER) / (CARD.y + ROW_GAP)))
	var lane: float = b.x - COL_GAP / 2.0 + float((row % 5) - 2) * 6.0
	if lane < a.x + 8.0:
		lane = (a.x + b.x) / 2.0
	var corners: Array[Vector2] = [a, Vector2(lane, a.y), Vector2(lane, b.y), b]
	var pts: PackedVector2Array = _rounded(corners, CORNER)
	_board.draw_polyline(pts, Color(0, 0, 0, 0.22), width + 2.0, true)
	_board.draw_polyline(pts, col, width, true)
	var tip: Vector2 = b - Vector2(1, 0)
	_board.draw_colored_polygon(PackedVector2Array([tip, tip + Vector2(-10, -6), tip + Vector2(-10, 6)]), col)


## A polyline through the corner points with each inner corner replaced by a
## quarter-circle-like arc of the given radius.
func _rounded(points: Array[Vector2], radius: float) -> PackedVector2Array:
	var out := PackedVector2Array([points[0]])
	for i: int in range(1, points.size() - 1):
		var p0: Vector2 = points[i - 1]
		var p1: Vector2 = points[i]
		var p2: Vector2 = points[i + 1]
		var r: float = minf(radius, minf(p0.distance_to(p1), p1.distance_to(p2)) / 2.0)
		if r < 0.5:
			out.append(p1)
			continue
		var start: Vector2 = p1 + (p0 - p1).normalized() * r
		var end: Vector2 = p1 + (p2 - p1).normalized() * r
		for k: int in 9:
			var t: float = float(k) / 8.0
			out.append(start.bezier_interpolate(p1, p1, end, t))
	out.append(points[points.size() - 1])
	return out


# ---------------------------------------------------------------- advisor

func _fill_advisor() -> void:
	var box: VBoxContainer = _advisor_box
	var frame := PanelContainer.new()
	frame.theme_type_variation = "DialogPanel"
	box.add_child(frame)
	var inner := UiKit.vbox(6)
	frame.add_child(inner)
	var portrait_row := UiKit.hbox(8)
	inner.add_child(portrait_row)
	var civ: String = _player.civ
	portrait_row.add_child(UiKit.icon_rect(SpriteBank.get_texture("civilizations", civ, "leader"), 72))
	var who := UiKit.vbox(2)
	who.add_child(UiKit.label(Data.t("adv_science") if kind == "techs" else Data.t("adv_culture"), 15, UiKit.ACCENT))
	who.add_child(UiKit.label(Data.t("adv_rate", [_science]), 12, UiKit.MUTED))
	portrait_row.add_child(who)
	var bubble := PanelContainer.new()
	bubble.add_theme_stylebox_override("panel", UiKit.frame_box("parchment_frame", 10))
	inner.add_child(bubble)
	var tip := UiKit.label(_advice_text(), 13, INK)
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD
	tip.custom_minimum_size.x = 200
	bubble.add_child(tip)
	var rec: String = _recommend()
	if not rec.is_empty():
		var go := UiKit.primary(Data.t("adv_take", [Data.name_of(kind, rec)]), func() -> void: _pick(rec))
		go.icon = UiKit.object_icon(kind, rec)
		go.expand_icon = true
		go.add_theme_constant_override("icon_max_width", 24)
		inner.add_child(go)
	# Current target and goal.
	var current: String = _player.research if kind == "techs" else _player.civic
	if not current.is_empty():
		var progress: int = _player.research_progress if kind == "techs" else _player.civic_progress
		box.add_child(UiKit.label(Data.t("tree_research", [Data.name_of(kind, current)]), 14))
		box.add_child(UiKit.progress(progress, _cost(current), Color("#c07a10"), "%d/%d · %s" % [progress, _cost(current), Data.t("tree_turns", [_turns(current)])], 0, 18))
	if kind == "techs" and not _player.research_goal.is_empty():
		var goal := UiKit.hbox(4)
		goal.add_child(UiKit.icon_rect(UiKit.object_icon("techs", _player.research_goal), 24))
		goal.add_child(UiKit.label(Data.t("tree_goal", [Data.name_of("techs", _player.research_goal)]), 13, UiKit.ACCENT))
		box.add_child(goal)
	# Legend.
	var legend := UiKit.vbox(3)
	for st: String in ["known", "current", "available", "locked"]:
		var row := UiKit.hbox(6)
		var sw := Panel.new()
		sw.custom_minimum_size = Vector2(22, 14)
		sw.add_theme_stylebox_override("panel", UiKit.frame_box("node_" + st, 0))
		row.add_child(sw)
		row.add_child(UiKit.label(Data.t("tree_state_" + st), 12, UiKit.MUTED))
		legend.add_child(row)
	box.add_child(legend)
	box.add_child(UiKit.label(Data.t("tree_hint"), 11, UiKit.MUTED))
	(box.get_child(box.get_child_count() - 1) as Label).autowrap_mode = TextServer.AUTOWRAP_WORD


## The advisor's pick: the available item that unlocks the most per point of cost.
func _recommend() -> String:
	var opts: Array[String] = _world.available_techs(game.human) if kind == "techs" else _world.available_civics(game.human)
	var best: String = ""
	var best_score := -1.0
	for id: String in opts:
		var value: float = 1.0 + float((_unlocks.get(id, []) as Array).size()) + float((_world.data.find(kind, id).get("effects", []) as Array).size())
		var score: float = value / float(maxi(1, _cost(id)))
		if score > best_score:
			best_score = score
			best = id
	return best


func _advice_text() -> String:
	var rec: String = _recommend()
	if rec.is_empty():
		return Data.t("adv_done")
	var names: PackedStringArray = []
	for u: Array in _unlocks.get(rec, []):
		names.append(Data.name_of(str(u[0]), str(u[1])))
	if names.is_empty():
		for e: Dictionary in _world.data.find(kind, rec).get("effects", []):
			names.append(UiKit.effect_text(e))
	if names.is_empty():
		return Data.t("adv_tip_plain", [Data.name_of(kind, rec), _turns(rec)])
	return Data.t("adv_tip", [Data.name_of(kind, rec), ", ".join(names), _turns(rec)])
