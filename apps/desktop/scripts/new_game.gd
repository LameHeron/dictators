class_name NewGameScreen
extends Control
## New game, in two steps.
## 1. Map: a list of maps (generator presets, the Earth, scenarios) on the left,
##    a preview of the chosen map and its settings (size, seed, resources) on the right.
## 2. Civilization: a list of civilizations with their leader portraits and the
##    icons of their unique units and buildings on the left, the chosen one in
##    detail and the game settings (rivals, speed, difficulty) on the right.

const SIZES: Array[Vector2i] = [Vector2i(60, 40), Vector2i(100, 60), Vector2i(140, 84), Vector2i(200, 120)]
const SIZE_KEYS: Array[String] = ["setup_size_small", "setup_size_normal", "setup_size_large", "setup_size_huge"]
## The Earth maps (maps/earth/<size>.yaml, built by tools/gen_earth) and their labels.
const EARTH_SIZES: Array[String] = ["medium", "large", "very_large", "huge"]
const EARTH_SIZE_KEYS: Array[String] = ["setup_size_medium", "setup_size_large", "setup_size_very_large", "setup_size_giant"]
const ABUNDANCE: Array[String] = ["scarce", "normal", "rich"]
const CONCEALMENT: Array[String] = ["shallow", "normal", "deep"]
const UNIQUE_TYPES: Array[String] = ["units", "buildings", "districts"]
const LIST_WIDTH: float = 440.0
const MAP_ROW_HEIGHT: float = 100.0
const CIV_ROW_HEIGHT: float = 112.0
const PORTRAIT: float = 96.0        # leader.png is 48x48: shown at 2x in the list
const BIG_PORTRAIT: float = 144.0   # and at 3x in the details
const THUMB := Vector2(120, 72)
const THUMB_SIZE := Vector2i(60, 36)  # generated maps drawn for the list thumbnails
const THUMB_SEED: int = 7

var app: Node
var on_start: Callable = Callable()   # network games: gets the setup instead of starting a game
var step: int = 0                   # 0 = map, 1 = civilization

# Map step
var _map_refs: Array[String] = []   # "generator:<id>", "earth" or "scenario:<rel>"
var _map_selected: int = 0
var _size: OptionButton
var _size_refs: Array[String] = []  # for Earth: the map file of each size entry
var _seed: SpinBox
var _abundance: OptionButton
var _concealment: OptionButton
var _preview: TextureRect
var _preview_note: Label
var _preview_caption: Label
var _thumbs: Array[TextureRect] = []

# Civilization step
var _civ_ids: Array[String] = []
var _civ_selected: int = 0
var _civ_detail: VBoxContainer
var _rivals: SpinBox
var _speed: OptionButton
var _difficulty: OptionButton
var _speed_ids: Array[String] = []
var _difficulty_ids: Array[String] = []

# Layout
var _title_box: Control
var _list: VBoxContainer
var _list_scroll: ScrollContainer
var _right: VBoxContainer
var _back_button: Button
var _next_button: Button

# Map pictures are drawn on worker threads; finished ones are cached by key.
var _images: Dictionary = {}        # key -> { image: Image, info: { w, h, starts } }
var _tasks: Dictionary = {}         # key -> WorkerThreadPool task id
var _wanted_key: String = ""
var _mutex := Mutex.new()
var _done: Array = []               # [key, entry] pairs handed over by the workers
var _terrain_colors: Dictionary = {}


func _ready() -> void:
	for t: Dictionary in Data.data.all("terrain"):
		_terrain_colors[str(t["id"])] = Color.html(str(t.get("color", "#ff00ff")))
	_collect_maps()
	for c: Dictionary in Data.data.all("civilizations"):
		if bool(c.get("playable", true)):
			_civ_ids.append(str(c["id"]))
	_build_controls()
	_build_layout()
	_show_step(0)


func _exit_tree() -> void:
	for id: int in _tasks.values():
		WorkerThreadPool.wait_for_task_completion(id)
	_tasks.clear()


func _process(_delta: float) -> void:
	_mutex.lock()
	var done: Array = _done.duplicate()
	_done.clear()
	_mutex.unlock()
	for pair: Array in done:
		var key: String = pair[0]
		if _tasks.has(key):
			WorkerThreadPool.wait_for_task_completion(int(_tasks[key]))
			_tasks.erase(key)
		_images[key] = pair[1]
		_on_image(key)


## Whether every map picture asked for so far is drawn (used by the smoke tour).
func previews_ready() -> bool:
	return _tasks.is_empty() and _images.has(_wanted_key)


# ------------------------------------------------------------------ data


func _collect_maps() -> void:
	for g: String in Data.generator_ids():
		_map_refs.append("generator:" + g)
	for e: String in EARTH_SIZES:
		if Data.map_paths().has("earth/%s.json" % e):
			_map_refs.append("earth")
			break
	for m: String in Data.map_paths():
		if m.begins_with("earth/") or m.begins_with("tests/"):
			continue
		_map_refs.append("scenario:" + m)


func _map_title(ref: String) -> String:
	if ref.begins_with("generator:"):
		return Data.text(Data.load_generator(ref.substr(10)))
	if ref == "earth":
		return Data.t("setup_earth_name")
	return ref.substr(9).get_file().get_basename().capitalize()


func _map_kind(ref: String) -> String:
	if ref.begins_with("generator:"):
		return Data.t("setup_kind_generator")
	if ref == "earth":
		return Data.t("setup_kind_earth")
	return Data.t("setup_kind_scenario")


func _map_description(ref: String) -> String:
	if ref.begins_with("generator:"):
		var key: String = "setup_desc_" + ref.substr(10)
		var text: String = Data.t(key)
		return "" if text == key else text
	return Data.t("setup_desc_earth" if ref == "earth" else "setup_desc_scenario")


## The map file behind a reference and size choice ("" for a generator).
func _map_file(ref: String, size_index: int) -> String:
	if ref == "earth":
		var refs: Array[String] = _earth_files()
		return refs[clampi(size_index, 0, refs.size() - 1)] if not refs.is_empty() else ""
	if ref.begins_with("scenario:"):
		var rel: String = ref.substr(9)
		return rel if rel.ends_with(".json") else rel.get_basename() + ".json"
	return ""


func _earth_files() -> Array[String]:
	var out: Array[String] = []
	for e: String in EARTH_SIZES:
		if Data.map_paths().has("earth/%s.json" % e):
			out.append("earth/%s.json" % e)
	return out


func _map_dims(rel: String) -> Vector2i:
	var f := FileAccess.open(Data.map_path(rel), FileAccess.READ)
	if f == null:
		return Vector2i.ZERO
	# The width and height come first in the built JSON; avoid parsing the whole map.
	var head: String = f.get_buffer(512).get_string_from_utf8()
	var w := RegEx.create_from_string("\"width\":\\s*(\\d+)").search(head)
	var h := RegEx.create_from_string("\"height\":\\s*(\\d+)").search(head)
	return Vector2i(int(w.get_string(1)) if w else 0, int(h.get_string(1)) if h else 0)


## [type, id] of the civilization's unique units, buildings and districts.
func _uniques(civ: String, only_type: String = "") -> Array:
	var out: Array = []
	for type_name: String in UNIQUE_TYPES:
		if not only_type.is_empty() and type_name != only_type:
			continue
		for item: Dictionary in Data.data.all(type_name):
			if str(item.get("unique_to", "")) == civ:
				out.append([type_name, str(item["id"])])
	return out


# ------------------------------------------------------------------ layout


func _build_layout() -> void:
	var bg := ColorRect.new()
	bg.color = UiKit.BG_DARK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	add_child(margin)
	var dialog := PanelContainer.new()
	dialog.theme_type_variation = "DialogPanel"
	margin.add_child(dialog)
	var box := UiKit.vbox(10)
	dialog.add_child(box)
	_title_box = CenterContainer.new()
	box.add_child(_title_box)
	var body := UiKit.hbox(14)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(body)
	_list_scroll = ScrollContainer.new()
	_list_scroll.custom_minimum_size.x = LIST_WIDTH
	_list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_list_scroll)
	_list = UiKit.vbox(6)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.add_child(_list)
	var right_panel := PanelContainer.new()
	right_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(right_panel)
	var right_scroll := ScrollContainer.new()
	right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_panel.add_child(right_scroll)
	_right = UiKit.vbox(10)
	_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_scroll.add_child(_right)
	var buttons := UiKit.hbox(10)
	buttons.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(buttons)
	_back_button = UiKit.button(Data.t("menu_back"), _back, 120)
	buttons.add_child(_back_button)
	_next_button = UiKit.primary(Data.t("setup_next"), _next, 160)
	buttons.add_child(_next_button)


## The option controls live across steps, so the choices survive going back and forth.
func _build_controls() -> void:
	_size = OptionButton.new()
	_size.item_selected.connect(func(_i: int) -> void: _request_preview())
	_seed = SpinBox.new()
	_seed.max_value = 999999
	_seed.value = randi() % 100000
	_seed.value_changed.connect(func(_v: float) -> void: _request_preview())
	_abundance = OptionButton.new()
	for k: String in ABUNDANCE:
		_abundance.add_item(Data.t("setup_" + k))
	_abundance.select(1)
	_concealment = OptionButton.new()
	for k2: String in CONCEALMENT:
		_concealment.add_item(Data.t("setup_" + k2))
	_concealment.select(1)
	_rivals = SpinBox.new()
	_rivals.min_value = 1
	_rivals.max_value = maxi(1, _civ_ids.size() - 1)
	_rivals.value = mini(3, int(_rivals.max_value))
	_speed = OptionButton.new()
	var speeds: Dictionary = Data.data.rule("speeds", {})
	for sp: Dictionary in speeds.get("list", []):
		_speed_ids.append(str(sp["id"]))
		_speed.add_item(Data.t("speed_" + str(sp["id"]), [Data.data.rule_int("calendar.max_turns", 500) * int(sp["pct"]) / 100]))
	_speed.select(maxi(0, _speed_ids.find(str(speeds.get("default", "standard")))))
	_difficulty = OptionButton.new()
	var diffs: Dictionary = Data.data.rule("difficulty", {})
	for df: Dictionary in diffs.get("list", []):
		_difficulty_ids.append(str(df["id"]))
		_difficulty.add_item(Data.t("diff_" + str(df["id"])))
	_difficulty.select(maxi(0, _difficulty_ids.find(str(diffs.get("default", "prince")))))
	_fill_sizes()


func show_step(s: int) -> void:
	_show_step(s)


func _show_step(s: int) -> void:
	step = s
	for c: Control in [_size, _seed, _abundance, _concealment, _rivals, _speed, _difficulty]:
		if c.get_parent() != null:
			c.get_parent().remove_child(c)
	UiKit.clear(_title_box)
	UiKit.clear(_list)
	UiKit.clear(_right)
	_thumbs.clear()
	_preview = null
	_civ_detail = null
	_title_box.add_child(UiKit.title(Data.t("setup_title_map" if s == 0 else "setup_title_civ")))
	_next_button.text = Data.t("setup_next" if s == 0 else "menu_start")
	if s == 0:
		_build_map_step()
	else:
		_build_civ_step()


func _back() -> void:
	if step == 1:
		_show_step(0)
	else:
		app.call("show_main_menu")


func _next() -> void:
	if step == 0:
		_show_step(1)
	else:
		_start()


## A tall, selectable list row (a CardButton toggled within a group); returns its content row.
func _list_row(height: float, group: ButtonGroup, selected: bool, action: Callable) -> HBoxContainer:
	var b := Button.new()
	b.theme_type_variation = "CardButton"
	b.toggle_mode = true
	b.button_group = group
	b.button_pressed = selected
	b.custom_minimum_size = Vector2(0, height)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(action)
	var row := UiKit.hbox(12)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 10
	row.offset_right = -10
	row.offset_top = 6
	row.offset_bottom = -6
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(row)
	_list.add_child(b)
	return row


func _ignore(c: Control) -> Control:
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _scroll_to_selected(index: int) -> void:
	await get_tree().process_frame
	if index < _list.get_child_count():
		_list_scroll.ensure_control_visible(_list.get_child(index) as Control)


# ------------------------------------------------------------------ step 1: map


func _build_map_step() -> void:
	var group := ButtonGroup.new()
	for i: int in _map_refs.size():
		var ref: String = _map_refs[i]
		var row: HBoxContainer = _list_row(MAP_ROW_HEIGHT, group, i == _map_selected, _select_map.bind(i))
		var thumb := TextureRect.new()
		thumb.custom_minimum_size = THUMB
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		thumb.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		thumb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(_ignore(thumb))
		_thumbs.append(thumb)
		var mid := UiKit.vbox(2)
		mid.alignment = BoxContainer.ALIGNMENT_CENTER
		mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(_ignore(mid))
		mid.add_child(_ignore(UiKit.label(_map_title(ref), 18, UiKit.ACCENT)))
		mid.add_child(_ignore(UiKit.label(_map_kind(ref), 12, UiKit.MUTED)))
		var desc := UiKit.label(_map_description(ref), 12, UiKit.TEXT)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc.custom_minimum_size.x = LIST_WIDTH - THUMB.x - 60
		mid.add_child(_ignore(desc))
		_request_thumb(i)

	_preview = TextureRect.new()
	_preview.custom_minimum_size = Vector2(0, 260)
	_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var frame := PanelContainer.new()
	frame.theme_type_variation = "GoldPanel"
	frame.add_child(_preview)
	_preview_note = UiKit.label(Data.t("setup_drawing_map"), 16, UiKit.MUTED)
	_preview_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview_note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	frame.add_child(_preview_note)
	_right.add_child(frame)
	_preview_caption = UiKit.label("", 13, UiKit.MUTED)
	_preview_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_right.add_child(_preview_caption)
	_right.add_child(UiKit.label(Data.t("setup_map_options"), 15, UiKit.ACCENT))
	var grid := _grid()
	_right.add_child(grid)
	_row(grid, Data.t("setup_size"), _size)
	var seed_row := UiKit.hbox(6)
	seed_row.add_child(_seed)
	_seed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_row.add_child(UiKit.button(Data.t("setup_new_seed"), func() -> void: _seed.value = randi() % 100000))
	_row(grid, Data.t("setup_seed"), seed_row)
	_row(grid, Data.t("setup_abundance"), _abundance)
	_row(grid, Data.t("setup_concealment"), _concealment)
	_request_preview()
	_scroll_to_selected(_map_selected)


func select_map(i: int) -> void:
	_select_map(i)
	if step == 0 and i < _list.get_child_count():
		(_list.get_child(i) as Button).button_pressed = true


func _select_map(i: int) -> void:
	if i == _map_selected:
		return
	_map_selected = i
	_fill_sizes()
	_request_preview()


## Sizes of the selected map: generator sizes, the Earth map's own sizes, or the scenario's one.
func _fill_sizes() -> void:
	var ref: String = _map_refs[_map_selected] if _map_selected < _map_refs.size() else ""
	var keep: int = _size.selected
	var was_generator: bool = _size_refs.is_empty() and _size.item_count == SIZES.size()
	_size.clear()
	_size_refs.clear()
	_size.disabled = ref.begins_with("scenario:")
	if ref == "earth":
		for i: int in EARTH_SIZES.size():
			var rel: String = "earth/%s.json" % EARTH_SIZES[i]
			if not Data.map_paths().has(rel):
				continue
			var dims: Vector2i = _map_dims(rel)
			_size.add_item("%s (%d×%d)" % [Data.t(EARTH_SIZE_KEYS[i]), dims.x, dims.y])
			_size_refs.append(rel)
		_size.select(0)
		return
	if ref.begins_with("scenario:"):
		var d: Vector2i = _map_dims(_map_file(ref, 0))
		_size.add_item("%d×%d" % [d.x, d.y])
		_size.select(0)
		return
	for i2: int in SIZES.size():
		_size.add_item("%s (%d×%d)" % [Data.t(SIZE_KEYS[i2]), SIZES[i2].x, SIZES[i2].y] if i2 < 3 else Data.t(SIZE_KEYS[i2]))
	_size.select(keep if was_generator and keep >= 0 and keep < SIZES.size() else 1)


func _selected_size() -> Vector2i:
	var ref: String = _map_refs[_map_selected] if not _map_refs.is_empty() else ""
	if ref.begins_with("generator:") and _size.selected >= 0:
		return SIZES[_size.selected]
	return Vector2i.ZERO


func _selected_map() -> String:
	if _map_refs.is_empty():
		return "generator:continents"
	var ref: String = _map_refs[_map_selected]
	if ref == "earth" and not _size_refs.is_empty():
		return "scenario:" + _size_refs[maxi(0, _size.selected)]
	return ref


# ------------------------------------------------------------------ map pictures


## Key of a map picture: a generated map depends on its size and seed, a map file only on the file.
func _key_for(ref: String, size_index: int, seed_: int, thumb: bool) -> String:
	if ref.begins_with("generator:"):
		# Thumbnails show a typical map of the preset (small size, fixed seed).
		return "%s|%s" % [ref, "thumb" if thumb else "%d|%d" % [size_index, seed_]]
	return "file|" + _map_file(ref, 0 if thumb else size_index)


func _request_thumb(i: int) -> void:
	var ref: String = _map_refs[i]
	var key: String = _key_for(ref, 0, THUMB_SEED, true)
	if _images.has(key):
		_set_thumb(i, _images[key])
		return
	_spawn(key, ref, _map_file(ref, 0), THUMB_SIZE, THUMB_SEED)


func _request_preview() -> void:
	if step != 0 or _preview == null or _map_refs.is_empty():
		return
	var ref: String = _map_refs[_map_selected]
	var size_index: int = maxi(0, _size.selected)
	var key: String = _key_for(ref, size_index, int(_seed.value), false)
	_wanted_key = key
	if _images.has(key):
		_on_image(key)
		return
	_preview.texture = null
	_preview_note.visible = true
	_preview_caption.text = ""
	var size: Vector2i = SIZES[size_index] if ref.begins_with("generator:") and size_index < SIZES.size() else Vector2i.ZERO
	_spawn(key, ref, _map_file(ref, size_index), size, int(_seed.value))


func _spawn(key: String, ref: String, file: String, size: Vector2i, seed_: int) -> void:
	if _tasks.has(key):
		return
	var path: String = Data.map_path(file) if not file.is_empty() else ""
	var preset: Dictionary = Data.load_generator(ref.substr(10)) if ref.begins_with("generator:") else {}
	_tasks[key] = WorkerThreadPool.add_task(_draw_task.bind(key, Data.data, preset, path, size, seed_), true)


## Worker: build or load the map and paint it. Touches no nodes.
func _draw_task(key: String, data: GameData, preset: Dictionary, path: String, size: Vector2i, seed_: int) -> void:
	var m: HexMap = null
	if not path.is_empty():
		m = HexMap.from_file(path)
	elif not preset.is_empty():
		m = MapGenerator.generate(data, preset, seed_, size.x, size.y)
	var entry: Dictionary = {"image": null, "info": {}}
	if m != null:
		entry = {"image": _paint(m), "info": {"w": m.width, "h": m.height, "starts": m.starts.size()}}
	_mutex.lock()
	_done.append([key, entry])
	_mutex.unlock()


## The map as an image: terrain colors on staggered hex rows, starting spots as white dots.
func _paint(m: HexMap) -> Image:
	var img := Image.create(m.width * 2 + 1, m.height * 2, false, Image.FORMAT_RGB8)
	img.fill(UiKit.BG_DARK)
	for y: int in m.height:
		for x: int in m.width:
			var col: Color = _terrain_colors.get(m.terrain_at(Vector2i(x, y)), Color.MAGENTA)
			img.fill_rect(Rect2i(x * 2 + (y & 1), y * 2, 2, 2), col)
	for s: Dictionary in m.starts:
		var sx: int = int(s.get("x", 0)) * 2 + (int(s.get("y", 0)) & 1)
		var sy: int = int(s.get("y", 0)) * 2
		img.fill_rect(Rect2i(sx - 1, sy - 1, 4, 4).intersection(Rect2i(Vector2i.ZERO, img.get_size())), Color.BLACK)
		img.fill_rect(Rect2i(sx, sy, 2, 2).intersection(Rect2i(Vector2i.ZERO, img.get_size())), Color.WHITE)
	return img


func _on_image(key: String) -> void:
	var entry: Dictionary = _images[key]
	for i: int in _thumbs.size():
		if _key_for(_map_refs[i], 0, THUMB_SEED, true) == key:
			_set_thumb(i, entry)
	if key != _wanted_key or step != 0 or _preview == null:
		return
	var img: Image = entry.get("image")
	_preview.texture = ImageTexture.create_from_image(img) if img != null else null
	_preview_note.visible = img == null
	var info: Dictionary = entry.get("info", {})
	var caption: String = Data.t("setup_map_dims", [int(info.get("w", 0)), int(info.get("h", 0))])
	if int(info.get("starts", 0)) > 0:
		caption += "  ·  " + Data.t("setup_map_starts", [int(info["starts"])])
	_preview_caption.text = caption


func _set_thumb(i: int, entry: Dictionary) -> void:
	var img: Image = entry.get("image")
	if img != null and i < _thumbs.size() and is_instance_valid(_thumbs[i]):
		_thumbs[i].texture = ImageTexture.create_from_image(img)


# ------------------------------------------------------------------ step 2: civilization


func _build_civ_step() -> void:
	var group := ButtonGroup.new()
	for i: int in _civ_ids.size():
		var civ: Dictionary = Data.data.find("civilizations", _civ_ids[i])
		var row: HBoxContainer = _list_row(CIV_ROW_HEIGHT, group, i == _civ_selected, _select_civ.bind(i))
		row.add_child(_portrait(_civ_ids[i], PORTRAIT, Color.html(str(civ.get("color", "#ffffff")))))
		var mid := UiKit.vbox(3)
		mid.alignment = BoxContainer.ALIGNMENT_CENTER
		mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(_ignore(mid))
		mid.add_child(_ignore(UiKit.label(Data.text(civ), 20, UiKit.ACCENT)))
		mid.add_child(_ignore(UiKit.label(Data.text(civ, "leader"), 13, UiKit.MUTED)))
		var icons := UiKit.hbox(4)
		icons.mouse_filter = Control.MOUSE_FILTER_IGNORE
		mid.add_child(icons)
		for u: Array in _uniques(_civ_ids[i]):
			var icon: TextureRect = UiKit.icon_rect(UiKit.object_icon(u[0], u[1]), 32)
			icon.mouse_filter = Control.MOUSE_FILTER_PASS
			icon.tooltip_text = Data.name_of(u[0], u[1])
			icons.add_child(icon)
	_civ_detail = UiKit.vbox(8)
	_right.add_child(_civ_detail)
	_right.add_child(UiKit.label(Data.t("setup_game_options"), 15, UiKit.ACCENT))
	var grid := _grid()
	_right.add_child(grid)
	_row(grid, Data.t("setup_rivals"), _rivals)
	_row(grid, Data.t("setup_speed"), _speed)
	_row(grid, Data.t("setup_difficulty"), _difficulty)
	_fill_civ_detail()
	_scroll_to_selected(_civ_selected)


func select_civ(id: String) -> void:
	var i: int = _civ_ids.find(id)
	if i < 0:
		return
	_select_civ(i)
	if step == 1 and i < _list.get_child_count():
		(_list.get_child(i) as Button).button_pressed = true
		_scroll_to_selected(i)


func _select_civ(i: int) -> void:
	_civ_selected = i
	_fill_civ_detail()


## Leader portrait in a frame of the player color.
func _portrait(civ_id: String, size: float, color: Color) -> Control:
	var frame := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color.BLACK
	sb.border_color = color
	sb.set_border_width_all(3)
	sb.set_content_margin_all(3)
	frame.add_theme_stylebox_override("panel", sb)
	frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(UiKit.icon_rect(SpriteBank.get_texture("civilizations", civ_id, "leader"), size))
	return frame


func _fill_civ_detail() -> void:
	if _civ_detail == null:
		return
	UiKit.clear(_civ_detail)
	var id: String = _civ_ids[_civ_selected]
	var civ: Dictionary = Data.data.find("civilizations", id)
	var head := UiKit.hbox(16)
	_civ_detail.add_child(head)
	head.add_child(_portrait(id, BIG_PORTRAIT, Color.html(str(civ.get("color", "#ffffff")))))
	var who := UiKit.vbox(4)
	who.alignment = BoxContainer.ALIGNMENT_CENTER
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(who)
	who.add_child(UiKit.label(Data.text(civ), 26, UiKit.ACCENT))
	who.add_child(UiKit.label(Data.t("setup_leader", [Data.text(civ, "leader")]), 15, UiKit.TEXT))
	var ability: Dictionary = civ.get("ability", {})
	if not ability.is_empty():
		who.add_child(UiKit.label(Data.text(ability), 15, Color("#ffe8a0")))
		var d := UiKit.label(Data.text(ability, "description"), 13, UiKit.MUTED)
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d.custom_minimum_size.x = 260
		who.add_child(d)
	for type_name: String in UNIQUE_TYPES:
		var items: Array = _uniques(id, type_name)
		if items.is_empty():
			continue
		_civ_detail.add_child(UiKit.label(Data.t("setup_unique_" + type_name), 15, UiKit.ACCENT))
		for u: Array in items:
			_civ_detail.add_child(_unique_row(u[0], u[1]))


func _unique_row(type_name: String, id: String) -> Control:
	var item: Dictionary = Data.data.find(type_name, id)
	var row := UiKit.hbox(10)
	row.add_child(UiKit.icon_rect(UiKit.object_icon(type_name, id), 40))
	var col := UiKit.vbox(1)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(col)
	var title: String = Data.text(item)
	if item.has("replaces"):
		title += "  " + Data.t("setup_replaces", [Data.name_of(type_name, str(item["replaces"]))])
	col.add_child(UiKit.label(title, 14, UiKit.TEXT))
	var parts: PackedStringArray = []
	if type_name == "units":
		parts.append(Data.t("setup_unit_stats", [int(item.get("attack", 0)), int(item.get("defense", 0)), int(item.get("moves", 1))]))
	else:
		for e: Dictionary in item.get("effects", []):
			var t: String = UiKit.effect_text(e)
			if not t.is_empty():
				parts.append(t)
	var tech: String = str(item.get("requires_tech", ""))
	if not tech.is_empty():
		parts.append(Data.t("setup_needs", [Data.name_of("techs", tech)]))
	var line := UiKit.rich("[color=#a8b0cc][font_size=12]%s[/font_size][/color]" % "; ".join(parts))
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(line)
	return row


# ------------------------------------------------------------------ shared


func _grid() -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 8)
	return grid


func _row(grid: GridContainer, text: String, control: Control) -> void:
	grid.add_child(UiKit.label(text))
	control.custom_minimum_size.x = 280
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(control)


func _start() -> void:
	Sfx.stop_music()
	var setup: Dictionary = {
		"map": _selected_map(),
		"size": _selected_size(),
		"seed": int(_seed.value),
		"civ": _civ_ids[_civ_selected],
		"rivals": int(_rivals.value),
		"abundance": ABUNDANCE[maxi(0, _abundance.selected)],
		"concealment": CONCEALMENT[maxi(0, _concealment.selected)],
		"speed": _speed_ids[maxi(0, _speed.selected)] if not _speed_ids.is_empty() else "standard",
		"difficulty": _difficulty_ids[maxi(0, _difficulty.selected)] if not _difficulty_ids.is_empty() else "prince",
	}
	if on_start.is_valid():
		on_start.call(setup)
	else:
		app.call("start_new_game", setup)
