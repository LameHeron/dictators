extends Node
## Dictators map editor. Paints terrain, resources, improvements, rivers and
## start positions on hex maps, runs the generator, saves YAML into maps/ and
## launches the game on the current map. Shares rendering and data with the game
## through libs/gdcore.

const TOOLS: Array[String] = ["terrain", "resources", "improvements", "rivers", "starts", "climate", "soil", "volcanoes"]
## Climate brushes: [temperature step, humidity step].
const CLIMATE_BRUSHES: Dictionary = {"warmer": [2.0, 0.0], "colder": [-2.0, 0.0], "wetter": [0.0, 10.0], "drier": [0.0, -10.0]}
const MAX_UNDO: int = 60

var renderer: MapRenderer
var camera: MapCamera
var minimap: Minimap
var map: HexMap
var ui_theme: Theme

var tool: String = "terrain"
var brush: String = "grassland"
var brush_size: int = 1
var fill_mode: bool = false
var erase: bool = false
var current_path: String = ""   # path relative to the repository, e.g. maps/scenarios/foo.yaml

var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []
var _painting: bool = false
var _river_last := Vector2i(-1, -1)
var _palette: VBoxContainer
var _status: Label
var _title: Label
var _ui: Control
var _dialogs: Control
var _minimap_dirty: bool = true


func _ready() -> void:
	RenderingServer.set_default_clear_color(UiKit.BG_DARK)
	ui_theme = UiKit.make_theme()
	renderer = MapRenderer.new()
	renderer.interactive = false
	renderer.show_grid = true
	add_child(renderer)
	camera = MapCamera.new()
	camera.renderer = renderer
	add_child(camera)
	camera.make_current()
	renderer.cell_hovered.connect(_on_hover)
	_build_ui()
	_new_map("New map", 60, 40, "ocean", true)
	Data.reloaded.connect(func() -> void:
		renderer.setup(Data.data, map)
		_build_palette())
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--smoke="):
			_smoke(a.substr(8))


## Developer check: opens the first scenario, takes a screenshot, quits.
func _smoke(png: String) -> void:
	# --smoke-gen=<preset>:<seed> generates a map instead; --smoke-focus=delta|stream|<terrain id> centers on one.
	var gen: String = ""
	var focus: String = ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--smoke-gen="):
			gen = arg.substr(12)
		elif arg.begins_with("--smoke-focus="):
			focus = arg.substr(14)
	if not gen.is_empty():
		var parts: PackedStringArray = gen.split(":")
		_set_map(MapGenerator.generate(Data.data, Data.load_generator(parts[0]), int(parts[1]) if parts.size() > 1 else 1))
	else:
		var maps: PackedStringArray = Data.map_paths()
		for rel: String in maps:
			if rel.begins_with("scenarios/"):
				_set_map(HexMap.from_file(Data.map_path(rel)))
				current_path = "maps/" + rel.get_basename() + ".yaml"
				_update_title()
				break
	camera.set_pixel_zoom(2.0)
	var target := Vector2i(-1, -1)
	for i0: int in map.size():
		var cell: Vector2i = map.cell_of(i0)
		var hit: bool = (focus == "delta" and map.deltas.has(cell)) or (focus == "stream" and map.river_size(cell) == 1 and map.rivers.size() > 0) \
			or (focus != "delta" and focus != "stream" and map.terrain_at(cell) == focus)
		if hit:
			target = cell
			break
	if target.x >= 0:
		camera.center_on(renderer.cell_center(target))
		camera.set_pixel_zoom(4.0)
		renderer.show_grid = false
	_set_tool("resources")
	for i: int in 8:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(png)
	get_tree().quit()


# ---------------------------------------------------------------- UI

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_ui = Control.new()
	_ui.theme = ui_theme
	_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_ui)

	var top := UiKit.panel()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_ui.add_child(top)
	var bar := HFlowContainer.new()
	bar.add_theme_constant_override("h_separation", 6)
	bar.add_theme_constant_override("v_separation", 4)
	top.add_child(bar)
	_title = UiKit.label(Data.t("ed_title"), 16, UiKit.ACCENT)
	bar.add_child(_title)
	bar.add_child(UiKit.button(Data.t("ed_new"), _dialog_new))
	bar.add_child(UiKit.button(Data.t("ed_open"), _dialog_open))
	bar.add_child(UiKit.button(Data.t("ed_save"), _save))
	bar.add_child(UiKit.button(Data.t("ed_save_as"), _dialog_save_as))
	bar.add_child(UiKit.button(Data.t("ed_generate"), _dialog_generate))
	bar.add_child(VSeparator.new())
	bar.add_child(UiKit.button(Data.t("ed_undo"), undo))
	bar.add_child(UiKit.button(Data.t("ed_redo"), redo))
	bar.add_child(VSeparator.new())
	bar.add_child(UiKit.button(Data.t("ed_play"), _play))
	bar.add_child(VSeparator.new())
	var grid_toggle := CheckBox.new()
	grid_toggle.text = "Grid"
	grid_toggle.button_pressed = true
	grid_toggle.toggled.connect(func(on: bool) -> void:
		renderer.show_grid = on
		renderer.queue_redraw())
	bar.add_child(grid_toggle)
	var res_toggle := CheckBox.new()
	res_toggle.text = Data.t("ed_resources")
	res_toggle.button_pressed = true
	res_toggle.toggled.connect(func(on: bool) -> void:
		renderer.show_resources = on
		renderer.queue_redraw())
	bar.add_child(res_toggle)
	var yield_toggle := CheckBox.new()
	yield_toggle.text = Data.t("city_yields")
	yield_toggle.toggled.connect(func(on: bool) -> void:
		renderer.show_yields = on
		renderer.queue_redraw())
	bar.add_child(yield_toggle)

	var left := UiKit.panel(Vector2(230, 0))
	left.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	left.offset_top = 92
	left.offset_bottom = -36
	_left = left
	_top = top
	_ui.add_child(left)
	var scroll := ScrollContainer.new()
	left.add_child(scroll)
	_palette = UiKit.vbox(4)
	_palette.custom_minimum_size.x = 210
	scroll.add_child(_palette)
	_build_palette()

	minimap = Minimap.new()
	minimap.renderer = renderer
	minimap.camera = camera
	minimap.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	minimap.offset_left = -250
	minimap.offset_top = -196
	minimap.offset_right = -10
	minimap.offset_bottom = -42
	minimap.jump_requested.connect(func(p: Vector2) -> void: camera.center_on(p))
	_ui.add_child(minimap)

	_status = UiKit.label("", 13, UiKit.MUTED)
	_status.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_status.offset_top = -30
	_status.offset_left = 240
	_ui.add_child(_status)

	_dialogs = Control.new()
	_dialogs.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dialogs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_dialogs)
	_ui.resized.connect(_layout)
	top.resized.connect(_layout)
	_layout.call_deferred()


var _left: PanelContainer
var _top: PanelContainer


## Keeps the palette under the (wrapping) toolbar and sizes the minimap to the window.
func _layout() -> void:
	if _top == null:
		return
	_left.offset_top = _top.size.y + 4
	var mw: float = clampf(_ui.size.x * 0.17, 200.0, 380.0)
	minimap.offset_left = -mw - 10
	minimap.offset_top = -mw * 0.62 - 42


func _build_palette() -> void:
	UiKit.clear(_palette)
	var tool_names: Dictionary = {
		"terrain": Data.t("ed_terrain"), "resources": Data.t("ed_resources"),
		"improvements": Data.t("ed_improvements"), "rivers": Data.t("ed_rivers"), "starts": Data.t("ed_starts"), "climate": Data.t("ed_climate"),
		"soil": Data.t("ed_soil"), "volcanoes": Data.t("ed_volcano"),
	}
	var tools := UiKit.vbox(2)
	_palette.add_child(tools)
	for t: String in TOOLS:
		var b := UiKit.button(tool_names[t], func() -> void: _set_tool(t))
		b.toggle_mode = true
		b.button_pressed = tool == t
		tools.add_child(b)
	_palette.add_child(HSeparator.new())
	var sizes := UiKit.hbox(4)
	for s: int in [1, 2, 3]:
		var sb := UiKit.button(Data.t("ed_brush_size", [s]), func() -> void:
			brush_size = s
			fill_mode = false
			_build_palette())
		sb.toggle_mode = true
		sb.button_pressed = brush_size == s and not fill_mode
		sizes.add_child(sb)
	_palette.add_child(sizes)
	if tool == "terrain":
		var fill := UiKit.button(Data.t("ed_fill"), func() -> void:
			fill_mode = not fill_mode
			_build_palette())
		fill.toggle_mode = true
		fill.button_pressed = fill_mode
		_palette.add_child(fill)
	if not tool in ["terrain", "climate", "soil", "volcanoes"]:
		var er := UiKit.button(Data.t("ed_erase"), func() -> void:
			erase = not erase
			_build_palette())
		er.toggle_mode = true
		er.button_pressed = erase
		_palette.add_child(er)
	_palette.add_child(HSeparator.new())
	match tool:
		"terrain":
			for t2: Dictionary in Data.data.all("terrain"):
				_palette_item(t2["id"], Data.text(t2), Color.html(str(t2["color"])))
		"resources":
			_deposit_controls()
			for r: Dictionary in Data.data.all("resources"):
				if str(r.get("kind", "")) == "manufactured":
					continue   # made by buildings, never on the map
				_palette_item(r["id"], Data.text(r), Color.html(str(r["color"])))
		"improvements":
			for imp: Dictionary in Data.data.all("improvements"):
				_palette_item(imp["id"], Data.text(imp), Color.html(str(imp["color"])))
		"rivers":
			var hint := UiKit.label(Data.t("ed_river_hint"), 12, UiKit.MUTED)
			hint.autowrap_mode = TextServer.AUTOWRAP_WORD
			_palette.add_child(hint)
		"climate":
			for k: String in CLIMATE_BRUSHES:
				_palette_item(k, Data.t("ed_climate_" + k), Climate.temp_color(24.0 if k == "warmer" else -20.0) if k in ["warmer", "colder"] else Climate.humidity_color(90.0 if k == "wetter" else 10.0))
			var hint2 := UiKit.label(Data.t("ed_climate_hint"), 12, UiKit.MUTED)
			hint2.autowrap_mode = TextServer.AUTOWRAP_WORD
			_palette.add_child(hint2)
			_palette.add_child(UiKit.button(Data.t("ed_climate_reset"), func() -> void:
				_snapshot()
				Climate.derive(map, Data.data)
				_changed()))
		"soil":
			for so: Dictionary in Data.data.all("soils"):
				_palette_item(so["id"], Data.text(so), Color.html(str(so["color"])))
			_palette_item("+fert", Data.t("ed_fertility_up"), Color("#3ad040"))
			_palette_item("-fert", Data.t("ed_fertility_down"), Color("#a05a2a"))
		"volcanoes":
			var vh := UiKit.label(Data.t("ed_volcano_hint"), 12, UiKit.MUTED)
			vh.autowrap_mode = TextServer.AUTOWRAP_WORD
			_palette.add_child(vh)
			var r1 := UiKit.hbox(4)
			r1.add_child(UiKit.label(Data.t("ed_volcano_freq"), 12))
			var fs := SpinBox.new()
			fs.min_value = 0.0
			fs.max_value = 20.0
			fs.step = 0.5
			fs.value = volcano_freq
			fs.value_changed.connect(func(v: float) -> void: volcano_freq = v)
			r1.add_child(fs)
			_palette.add_child(r1)
			var r2 := UiKit.hbox(4)
			r2.add_child(UiKit.label(Data.t("ed_volcano_power"), 12))
			var ps := SpinBox.new()
			ps.min_value = 1
			ps.max_value = 3
			ps.value = volcano_power
			ps.value_changed.connect(func(v: float) -> void: volcano_power = int(v))
			r2.add_child(ps)
			_palette.add_child(r2)
		"starts":
			_palette_item("", "—", Color.WHITE)
			for c: Dictionary in Data.data.all("civilizations"):
				_palette_item(c["id"], Data.text(c), Color.html(str(c["color"])))


var volcano_freq: float = 2.0   # % a turn for volcanoes placed or edited
var volcano_power: int = 2
var deposit_depth: int = -1    # -1 = rolled at game start
var deposit_amount: int = 0     # 0 = rolled at game start


## Depth and amount for painted deposits, limited to the resource's bounds.
func _deposit_controls() -> void:
	var dep: Dictionary = Data.data.find("resources", brush).get("deposit", {})
	var row := UiKit.hbox(4)
	row.add_child(UiKit.label(Data.t("ed_depth"), 12))
	var depth := OptionButton.new()
	depth.add_item(Data.t("ed_auto"), -1)
	var dmin: int = int((dep.get("depth", {}) as Dictionary).get("min", 0))
	var dmax: int = int((dep.get("depth", {}) as Dictionary).get("max", 0))
	for d: int in range(dmin, dmax + 1):
		depth.add_item(str(d), d)
	depth.select(maxi(0, depth.get_item_index(deposit_depth)))
	depth.item_selected.connect(func(i: int) -> void: deposit_depth = depth.get_item_id(i))
	row.add_child(depth)
	_palette.add_child(row)
	if not bool(dep.get("renewable", true)):
		var row2 := UiKit.hbox(4)
		row2.add_child(UiKit.label(Data.t("ed_amount"), 12))
		var amount := SpinBox.new()
		amount.min_value = 0
		amount.max_value = int((dep.get("amount", {}) as Dictionary).get("max", 0))
		amount.value = clampi(deposit_amount, 0, int(amount.max_value))
		amount.tooltip_text = Data.t("ed_amount_hint", [int((dep.get("amount", {}) as Dictionary).get("min", 0)), int(amount.max_value)])
		amount.value_changed.connect(func(v: float) -> void: deposit_amount = int(v))
		row2.add_child(amount)
		_palette.add_child(row2)


func _palette_item(id: String, text: String, color: Color) -> void:
	var b := UiKit.button(text, func() -> void:
		brush = id
		erase = false
		_build_palette())
	b.toggle_mode = true
	b.button_pressed = brush == id and not erase
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var icon := Image.create(14, 14, false, Image.FORMAT_RGB8)
	icon.fill(color)
	b.icon = ImageTexture.create_from_image(icon)
	_palette.add_child(b)


func _set_tool(t: String) -> void:
	tool = t
	erase = false
	fill_mode = false
	match t:
		"terrain":
			brush = "grassland"
		"resources":
			brush = Data.data.ids("resources")[0]
		"improvements":
			brush = Data.data.ids("improvements")[0]
		"starts":
			brush = ""
		"climate":
			brush = "warmer"
		"soil":
			brush = "chernozem"
		"volcanoes":
			brush = ""
	_build_palette()


func _status_text(text: String) -> void:
	_status.text = text


func _update_title() -> void:
	_title.text = "%s — %s (%d×%d)" % [Data.t("ed_title"), current_path if not current_path.is_empty() else map.name, map.width, map.height]


# ---------------------------------------------------------------- map lifecycle

func _set_map(m: HexMap) -> void:
	map = m
	var land: Dictionary = {}
	for t: Dictionary in Data.data.all("terrain"):
		land[t["id"]] = t.get("domain", "land") == "land"
	map.land_lookup = land
	Climate.ensure(map, Data.data)
	if not map.has_soils():
		LivingMap.derive_soils(map, Data.data)
	Volcanoes.ensure(map, Data.data)
	renderer.setup(Data.data, map)
	camera.center_on(renderer.world_size() / 2.0)
	camera.set_pixel_zoom(MapCamera.DEFAULT_PIXEL_ZOOM * maxf(1.0, roundf(UiScale.scale)))
	_undo.clear()
	_redo.clear()
	_minimap_dirty = true
	_update_title()


func _new_map(name: String, w: int, h: int, terrain: String, wrap: bool) -> void:
	var m := HexMap.filled(w, h, terrain)
	m.name = name
	m.wrap_x = wrap
	current_path = ""
	_set_map(m)


func _snapshot() -> void:
	_undo.append(map.to_dict())
	if _undo.size() > MAX_UNDO:
		_undo.remove_at(0)
	_redo.clear()


func undo() -> void:
	if _undo.is_empty():
		return
	_redo.append(map.to_dict())
	map.load_dict(_undo.pop_back())
	_changed()


func redo() -> void:
	if _redo.is_empty():
		return
	_undo.append(map.to_dict())
	map.load_dict(_redo.pop_back())
	_changed()


func _changed() -> void:
	renderer.queue_redraw()
	_minimap_dirty = true


func _process(_delta: float) -> void:
	if _minimap_dirty:
		_minimap_dirty = false
		minimap.refresh()


# ---------------------------------------------------------------- painting

func _unhandled_input(event: InputEvent) -> void:
	if not _dialogs.get_children().is_empty() or map == null:
		return
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed:
			_snapshot()
			_painting = true
			_river_last = Vector2i(-1, -1)
			_apply(_mouse_cell())
		else:
			_painting = false
			_finish_river()
		get_viewport().set_input_as_handled()
		return
	var motion := event as InputEventMouseMotion
	if motion != null and _painting and not fill_mode:
		_apply(_mouse_cell())
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and (key.meta_pressed or key.ctrl_pressed):
		if key.keycode == KEY_Z:
			if key.shift_pressed:
				redo()
			else:
				undo()
		elif key.keycode == KEY_S:
			_save()


func _mouse_cell() -> Vector2i:
	return renderer.cell_at(renderer.get_local_mouse_position())


func _apply(cell: Vector2i) -> void:
	if not map.in_bounds(cell):
		return
	match tool:
		"terrain":
			if fill_mode:
				MapIO.flood_fill(map, cell, brush)
				_drop_invalid()
			else:
				for c: Vector2i in map.cells_in_radius(cell, brush_size - 1):
					map.set_terrain(c, brush)
				_drop_invalid()
		"resources":
			for c2: Vector2i in map.cells_in_radius(cell, brush_size - 1):
				var res: Dictionary = Data.data.find("resources", brush)
				if erase:
					map.set_resource(c2, "")
				elif (res.get("terrain", []) as Array).has(map.terrain_at(c2)):
					map.set_resource(c2, brush)
					var dep: Dictionary = res.get("deposit", {})
					if deposit_depth >= 0 or deposit_amount > 0:
						var dmin: int = int((dep.get("depth", {}) as Dictionary).get("min", 0))
						var dmax: int = int((dep.get("depth", {}) as Dictionary).get("max", 0))
						var amin: int = int((dep.get("amount", {}) as Dictionary).get("min", 0))
						var amax: int = int((dep.get("amount", {}) as Dictionary).get("max", 0))
						var depth_v: int = clampi(deposit_depth if deposit_depth >= 0 else dmin, dmin, dmax)
						var amount_v: int = -1
						if not bool(dep.get("renewable", true)):
							amount_v = clampi(deposit_amount if deposit_amount > 0 else (amin + amax) / 2, amin, amax)
						map.deposits[map.wrap_cell(c2)] = {"depth": depth_v, "amount": amount_v}
		"improvements":
			for c3: Vector2i in map.cells_in_radius(cell, brush_size - 1):
				var imp: Dictionary = Data.data.find("improvements", brush)
				if erase:
					map.improvements.erase(c3)
				elif (imp.get("terrain", []) as Array).has(map.terrain_at(c3)):
					map.set_improvement(c3, str(imp["layer"]), brush)
		"rivers":
			if erase:
				map.remove_river(cell)
			elif _river_last.x < 0:
				_river_last = cell
			elif cell != _river_last and map.distance(cell, _river_last) == 1:
				if map.is_land_index(map.index_of(_river_last)):
					map.rivers[_river_last] = cell
					map.changed_all = true
				_river_last = cell
		"climate":
			Climate.ensure(map, Data.data)
			var step: Array = CLIMATE_BRUSHES.get(brush, [0.0, 0.0])
			for c4: Vector2i in map.cells_in_radius(cell, brush_size - 1):
				var i4: int = map.index_of(map.wrap_cell(c4))
				var env: Dictionary = Data.data.find("terrain", map.terrain[i4]).get("climate", {})
				var tr: Array = env.get("temp", [-60, 60])
				var hr: Array = env.get("humidity", [0, 100])
				map.temperature[i4] = clampf(map.temperature[i4] + float(step[0]), float(tr[0]), float(tr[1]))
				map.humidity[i4] = clampf(map.humidity[i4] + float(step[1]), maxf(0.0, float(hr[0])), minf(100.0, float(hr[1])))
			_painting = false
		"soil":
			if not map.has_soils():
				LivingMap.derive_soils(map, Data.data)
			for c5: Vector2i in map.cells_in_radius(cell, brush_size - 1):
				var i6: int = map.index_of(map.wrap_cell(c5))
				if not map.is_land_index(i6):
					continue
				if brush == "+fert" or brush == "-fert":
					map.fertility[i6] = clampf(map.fertility[i6] + (10.0 if brush == "+fert" else -10.0), 0.0, 100.0)
				else:
					map.soil[i6] = brush
					map.fertility[i6] = float(GameData.int_of(Data.data.find("soils", brush), "fertility", 50))
			_painting = false
		"volcanoes":
			var vc: Vector2i = map.wrap_cell(cell)
			if map.terrain_at(vc) == "volcano" or (map.volcanoes.has(vc) and map.is_land_index(map.index_of(vc))):
				map.volcanoes[vc] = {"freq": volcano_freq, "power": volcano_power}
			elif not map.is_land_index(map.index_of(vc)):
				if map.volcanoes.has(vc):
					map.volcanoes.erase(vc)
				else:
					map.volcanoes[vc] = {"freq": volcano_freq, "power": volcano_power}
				map.touch(vc)
			_painting = false
		"starts":
			var removed := false
			for i: int in range(map.starts.size() - 1, -1, -1):
				var s: Dictionary = map.starts[i]
				if Vector2i(int(s["x"]), int(s["y"])) == cell:
					map.starts.remove_at(i)
					removed = true
			if not removed and not erase and map.is_land_index(map.index_of(cell)):
				var entry: Dictionary = {"x": cell.x, "y": cell.y}
				if not brush.is_empty():
					for j: int in range(map.starts.size() - 1, -1, -1):
						if str(map.starts[j].get("civ", "")) == brush:
							map.starts.remove_at(j)
					entry["civ"] = brush
				map.starts.append(entry)
			_painting = false
	_changed()


## Ends a river stroke: the last land cell becomes a mouth/spring marker.
func _finish_river() -> void:
	if tool != "rivers" or _river_last.x < 0:
		return
	if map.is_land_index(map.index_of(_river_last)) and not map.rivers.has(_river_last):
		map.rivers[_river_last] = _river_last
		map.changed_all = true
	_river_last = Vector2i(-1, -1)
	_changed()


## Removes resources and improvements that no longer fit the terrain under them.
func _drop_invalid() -> void:
	for c: Vector2i in map.resources.keys():
		var res: Dictionary = Data.data.find("resources", map.resources[c])
		if not (res.get("terrain", []) as Array).has(map.terrain_at(c)):
			map.resources.erase(c)
	for c2: Vector2i in map.improvements.keys():
		var layers: Dictionary = map.improvements[c2]
		for layer: String in layers.keys():
			var imp: Dictionary = Data.data.find("improvements", layers[layer])
			if not (imp.get("terrain", []) as Array).has(map.terrain_at(c2)):
				map.set_improvement(c2, layer, "")
	for c3: Vector2i in map.rivers.keys():
		if not map.is_land_index(map.index_of(c3)):
			var up := false
			for n: Vector2i in map.neighbors(c3):
				if map.rivers.get(n) == c3:
					up = true
			if not up:
				map.rivers.erase(c3)
				map.changed_all = true


func _on_hover(cell: Vector2i) -> void:
	if map == null or not map.in_bounds(cell):
		return
	var text: String = "(%d, %d) %s" % [cell.x, cell.y, Data.name_of("terrain", map.terrain_at(cell))]
	var rid: String = map.resource_at(cell)
	if not rid.is_empty():
		text += " + " + Data.name_of("resources", rid)
		var dep: Dictionary = map.deposits.get(map.wrap_cell(cell), {})
		if not dep.is_empty():
			text += " (%s %d%s)" % [Data.t("ed_depth"), int(dep["depth"]), (", %s %d" % [Data.t("ed_amount"), int(dep["amount"])]) if int(dep["amount"]) >= 0 else ""]
	if map.has_river(cell):
		text += " + " + Data.name_of("features", "river")
	if map.has_soils() and not map.soil[map.index_of(map.wrap_cell(cell))].is_empty():
		var i7: int = map.index_of(map.wrap_cell(cell))
		text += " · " + Data.t("tile_soil", [Data.name_of("soils", map.soil[i7]), roundi(map.fertility[i7])])
	if map.volcanoes.has(map.wrap_cell(cell)):
		var vv: Dictionary = map.volcanoes[map.wrap_cell(cell)]
		text += " · " + Data.t("tile_volcano", [float(vv["freq"]), int(vv["power"])])
	if map.has_climate():
		var i5: int = map.index_of(map.wrap_cell(cell))
		var t5: float = map.temperature[i5]
		text += " · " + Data.t("tile_climate", [Climate.format_temp(t5), Data.t("zone_" + str(Climate.zone_for(Data.data, t5).get("id", ""))), roundi(map.humidity[i5])])
	_status_text(text)


# ---------------------------------------------------------------- files

func _repo_root() -> String:
	return ProjectSettings.globalize_path("res://").path_join("../..").simplify_path()


func _save() -> void:
	if current_path.is_empty():
		_dialog_save_as()
		return
	var abs_path: String = _repo_root().path_join(current_path)
	var err: Error = MapIO.save_yaml(map, abs_path, "Map made with the Dictators map editor.")
	if err != OK:
		_status_text(Data.t("ed_error", [error_string(err)]))
		return
	var output: Array = []
	var code: int = OS.execute(_repo_root().path_join("tools/build_data"), [], output, true)
	if code != 0:
		_status_text(Data.t("ed_error", ["\n".join(output)]))
		_show_text(Data.t("ed_error", [""]), "\n".join(output))
		return
	Data.reload()
	_status_text(Data.t("ed_saved", [current_path]))
	_update_title()


func _play() -> void:
	if current_path.is_empty():
		_dialog_save_as()
		return
	_save()
	var rel: String = current_path.trim_prefix("maps/")
	OS.create_process(OS.get_executable_path(), ["--path", _repo_root().path_join("apps/desktop"), "--", "--map=" + rel])


func _close_dialogs() -> void:
	UiKit.clear(_dialogs)


func _modal(min_size: Vector2) -> VBoxContainer:
	_close_dialogs()
	return UiKit.modal(_dialogs, min_size)


func _buttons(box: VBoxContainer, ok_text: String, ok: Callable) -> void:
	var row := UiKit.hbox(8)
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(UiKit.button(Data.t("menu_back"), _close_dialogs))
	row.add_child(UiKit.button(ok_text, ok, 120))
	box.add_child(row)


func _show_text(title: String, text: String) -> void:
	var box: VBoxContainer = _modal(Vector2(700, 0))
	box.add_child(UiKit.title(title))
	var l := UiKit.label(text, 12)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD
	box.add_child(l)
	box.add_child(UiKit.button("OK", _close_dialogs))


func _spin(min_v: int, max_v: int, value: int) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = min_v
	s.max_value = max_v
	s.value = value
	return s


func _dialog_new() -> void:
	var box: VBoxContainer = _modal(Vector2(380, 0))
	box.add_child(UiKit.title(Data.t("ed_new")))
	var name := LineEdit.new()
	name.text = "New map"
	var w: SpinBox = _spin(8, 256, 60)
	var h: SpinBox = _spin(8, 160, 40)
	var base := OptionButton.new()
	var ids: PackedStringArray = Data.data.ids("terrain")
	for t: String in ids:
		base.add_item(Data.name_of("terrain", t))
	var wrap := CheckBox.new()
	wrap.text = "wrap_x"
	wrap.button_pressed = true
	for pair: Array in [[Data.t("ed_name"), name], [Data.t("ed_width"), w], [Data.t("ed_height"), h], [Data.t("ed_terrain"), base], ["", wrap]]:
		var row := UiKit.hbox(8)
		var l := UiKit.label(pair[0])
		l.custom_minimum_size.x = 100
		row.add_child(l)
		row.add_child(pair[1])
		box.add_child(row)
	_buttons(box, Data.t("ed_new"), func() -> void:
		_new_map(name.text, int(w.value), int(h.value), ids[maxi(0, base.selected)], wrap.button_pressed)
		_close_dialogs())


func _dialog_open() -> void:
	var box: VBoxContainer = _modal(Vector2(420, 0))
	box.add_child(UiKit.title(Data.t("ed_open")))
	for rel: String in Data.map_paths():
		box.add_child(UiKit.button(rel.get_basename(), func() -> void:
			var m: HexMap = HexMap.from_file(Data.map_path(rel))
			if m != null:
				current_path = m.source if not m.source.is_empty() else "maps/" + rel.get_basename() + ".yaml"
				_set_map(m)
			_close_dialogs()))
	box.add_child(UiKit.button(Data.t("menu_back"), _close_dialogs))


func _dialog_save_as() -> void:
	var box: VBoxContainer = _modal(Vector2(420, 0))
	box.add_child(UiKit.title(Data.t("ed_save_as")))
	var name := LineEdit.new()
	name.text = current_path.get_file().get_basename() if not current_path.is_empty() else map.name.to_snake_case()
	name.custom_minimum_size.x = 300
	box.add_child(UiKit.label("maps/scenarios/<name>.yaml", 12, UiKit.MUTED))
	box.add_child(name)
	_buttons(box, Data.t("ed_save"), func() -> void:
		var file: String = name.text.strip_edges().to_snake_case()
		if file.is_empty():
			return
		current_path = "maps/scenarios/%s.yaml" % file
		if map.name.is_empty() or map.name == "New map":
			map.name = name.text
		_close_dialogs()
		_save())


func _dialog_generate() -> void:
	var box: VBoxContainer = _modal(Vector2(380, 0))
	box.add_child(UiKit.title(Data.t("ed_generate")))
	var preset := OptionButton.new()
	var ids: PackedStringArray = Data.generator_ids()
	for g: String in ids:
		preset.add_item(Data.text(Data.load_generator(g)))
	var seed_box: SpinBox = _spin(0, 999999, randi() % 100000)
	var w: SpinBox = _spin(16, 256, 80)
	var h: SpinBox = _spin(12, 160, 50)
	for pair: Array in [[Data.t("setup_map"), preset], [Data.t("setup_seed"), seed_box], [Data.t("ed_width"), w], [Data.t("ed_height"), h]]:
		var row := UiKit.hbox(8)
		var l := UiKit.label(pair[0])
		l.custom_minimum_size.x = 100
		row.add_child(l)
		row.add_child(pair[1])
		box.add_child(row)
	_buttons(box, Data.t("ed_generate"), func() -> void:
		if ids.is_empty():
			return
		var m: HexMap = MapGenerator.generate(Data.data, Data.load_generator(ids[maxi(0, preset.selected)]), int(seed_box.value), int(w.value), int(h.value))
		current_path = ""
		_set_map(m)
		_close_dialogs())
