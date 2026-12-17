class_name GameScreen
extends Node
## The main game screen: map, HUD, unit orders, turn flow, sounds and dialogs.
## All rule changes go through World commands; this node only shows state.

const DIR_KEYS: Dictionary = {
	KEY_D: 0, KEY_C: 1, KEY_Z: 2, KEY_A: 3, KEY_Q: 4, KEY_E: 5,
	KEY_KP_6: 0, KEY_KP_3: 1, KEY_KP_1: 2, KEY_KP_4: 3, KEY_KP_7: 4, KEY_KP_9: 5,
}

var app: Node
var world: World
var ui_theme: Theme
var human: int = 0

var renderer: MapRenderer
var camera: MapCamera
var minimap: Minimap
var hud: Control
var dialogs: Control
var selected: int = -1

var _status: HFlowContainer
var _discoveries: Array = []   # [kind, id] shown at the start of the human turn
var _new_era: String = ""       # era entered during the last round, shown at the start of the human turn
var _tile_panel: PanelContainer
var _tile_box: HBoxContainer
var _unit_tip: PanelContainer      # who owns the foreign units under the mouse
var _unit_tip_box: VBoxContainer
var _unit_tip_cell := Vector2i(-1, -1)
var _max_strength: float = 1.0
var _unit_box: VBoxContainer
var _log: RichTextLabel
var _tile_label: Label
var _turn_btn: TurnButton
var _busy_label: Label
var _dirty: bool = true
var _minimap_timer: float = 0.0
var _human_turn_pending: bool = false
var _prompted_research_turn: int = -1


func _ready() -> void:
	RenderingServer.set_default_clear_color(UiKit.BG_DARK)
	for p: Player in world.players:
		if p.human:
			human = p.id
			break
	# A network game: this computer plays its own seat (see NetPlay).
	var net: NetPlay = _net()
	if net != null:
		human = net.game.my_pid()
		net.screen = self
	renderer = MapRenderer.new()
	add_child(renderer)
	renderer.setup(world.data, world.map, world, human)
	renderer.lang = Data.language
	camera = MapCamera.new()
	camera.renderer = renderer
	camera.use_wasd = false
	add_child(camera)
	camera.make_current()
	apply_prefs()
	_build_hud()
	world.event.connect(_on_event)
	world.changed.connect(_mark_dirty)
	renderer.cell_pressed.connect(_on_cell_pressed)
	renderer.cell_hovered.connect(_on_cell_hovered)
	Data.reloaded.connect(func() -> void:
		world.data = Data.data
		renderer.setup(Data.data, world.map, world, human)
		_dirty = true)
	_center_on_start()
	_human_turn_pending = true


func _mark_dirty() -> void:
	_dirty = true


func _net() -> NetPlay:
	return app.get("net") as NetPlay if app != null else null


## True when the local player may act now (always, except in network games
## while another player moves).
func my_turn() -> bool:
	return not world.game_over and world.current == human and not world.command_lock


## Network games: the world after a turn package (see NetPlay.adopt).
func set_world(w: World) -> void:
	if world != null:
		if world.event.is_connected(_on_event):
			world.event.disconnect(_on_event)
		if world.changed.is_connected(_mark_dirty):
			world.changed.disconnect(_mark_dirty)
	close_dialogs()
	world = w
	world.event.connect(_on_event)
	world.changed.connect(_mark_dirty)
	selected = -1
	renderer.path.clear()
	renderer.setup(world.data, world.map, world, human)
	_human_turn_pending = true
	_dirty = true
	minimap.refresh()


func _center_on_start() -> void:
	var units: Array[Unit] = world.units_of(human)
	if not units.is_empty():
		camera.center_on_cell(units[0].cell)
	elif not world.cities_of(human).is_empty():
		camera.center_on_cell(world.cities_of(human)[0].cell)
	else:
		camera.center_on(renderer.world_size() / 2.0)


# ---------------------------------------------------------------- HUD

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Control.new()
	hud.theme = ui_theme
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(hud)

	var top := UiKit.panel()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	hud.add_child(top)
	# One bar: clickable resources and progress on the left, then the few
	# screens the bar does not lead to (diplomacy, cities) and the menu as
	# icons in the top-right corner.
	var bar := UiKit.hbox(10)
	top.add_child(bar)
	_status = HFlowContainer.new()
	_status.add_theme_constant_override("h_separation", 12)
	_status.add_theme_constant_override("v_separation", 4)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_status)
	var corner := UiKit.hbox(4)
	corner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(corner)
	_icon_button(corner, "diplomacy", "hud_diplomacy", func() -> void: Dialogs.diplomacy(self))
	_icon_button(corner, "energy", "hud_energy", func() -> void: EnergyScreen.open(self))
	_icon_button(corner, "cities", "hud_cities", func() -> void: Dialogs.cities(self))
	_icon_button(corner, "menu", "hud_menu", func() -> void: Dialogs.game_menu(self))
	_top_panel = top

	var log_panel := UiKit.panel(Vector2(0, 0))
	_log_panel = log_panel
	log_panel.modulate = Color(1, 1, 1, 0.92)
	log_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(log_panel)
	_log = UiKit.rich()
	_log.mouse_filter = Control.MOUSE_FILTER_IGNORE
	log_panel.add_child(_log)

	# Bottom right: the selected unit's card, then the round turn button.
	var right := UiKit.hbox(8)
	right.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	right.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	right.grow_vertical = Control.GROW_DIRECTION_BEGIN
	right.offset_right = -8
	right.offset_bottom = -8
	right.alignment = BoxContainer.ALIGNMENT_END
	hud.add_child(right)
	var unit_panel := UiKit.panel(Vector2(300, 0))
	unit_panel.size_flags_vertical = Control.SIZE_SHRINK_END
	right.add_child(unit_panel)
	_unit_box = UiKit.vbox(4)
	unit_panel.add_child(_unit_box)
	_turn_btn = TurnButton.new()
	_turn_btn.size_flags_vertical = Control.SIZE_SHRINK_END
	_turn_btn.activated.connect(_on_turn_button)
	right.add_child(_turn_btn)

	# Bottom left: map display modes over the minimap.
	var left := UiKit.vbox(4)
	left.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	left.grow_vertical = Control.GROW_DIRECTION_BEGIN
	left.offset_left = 8
	left.offset_bottom = -8
	hud.add_child(left)
	_climate_row = UiKit.hbox(2)
	left.add_child(_climate_row)
	for cv: String in MapOverlay.CLIMATE_VIEWS:
		var cb := UiKit.button(Data.t("climate_view_" + cv), func() -> void: set_climate_view(cv))
		cb.toggle_mode = true
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.add_theme_font_size_override("font_size", 10)
		cb.clip_text = true
		cb.custom_minimum_size = Vector2(0, 0)
		cb.tooltip_text = Data.t("climate_view_" + cv)
		_climate_row.add_child(cb)
	_climate_row.visible = false
	_mode_row = UiKit.hbox(2)
	left.add_child(_mode_row)
	for i: int in MapOverlay.MODES.size():
		var mode: String = MapOverlay.MODES[i]
		var key: String = "map_mode_" + (mode if not mode.is_empty() else "terrain")
		var mb := UiKit.button("", func() -> void: set_map_mode(mode))
		mb.toggle_mode = true
		mb.icon = _icon("map_" + (mode if not mode.is_empty() else "terrain"))
		mb.tooltip_text = "%s  [%d]" % [Data.t(key), i + 1]
		mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mb.expand_icon = false
		mb.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_mode_row.add_child(mb)
		_mode_buttons.append(mb)
	minimap = Minimap.new()
	minimap.renderer = renderer
	minimap.camera = camera
	minimap.jump_requested.connect(func(p: Vector2) -> void: camera.center_on(p))
	left.add_child(minimap)

	_tile_panel = UiKit.panel()
	_tile_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_tile_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_tile_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_tile_panel.offset_bottom = -8
	_tile_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tile_panel.visible = false
	hud.add_child(_tile_panel)
	_tile_box = UiKit.hbox(10)
	_tile_panel.add_child(_tile_box)
	_tile_label = UiKit.label("", 13, UiKit.TEXT)
	_unit_tip = UiKit.panel()
	_unit_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_unit_tip.visible = false
	hud.add_child(_unit_tip)
	_unit_tip_box = UiKit.vbox(2)
	_unit_tip_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_unit_tip.add_child(_unit_tip_box)

	_busy_label = UiKit.label(Data.t("hud_ai_thinking"), 18, UiKit.ACCENT)
	_busy_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_busy_label.visible = false
	hud.add_child(_busy_label)

	dialogs = Control.new()
	dialogs.set_anchors_preset(Control.PRESET_FULL_RECT)
	dialogs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(dialogs)
	hud.resized.connect(_layout)
	top.resized.connect(_layout)
	_layout.call_deferred()
	set_map_mode.call_deferred(map_mode)
	Sfx.music("era_" + world.player(human).era)


const ICON_DIR: String = "res://assets/ui/icons"
## Below this logical width toolbar buttons show only their icons.
const NARROW_WIDTH: float = 1180.0

var _top_panel: PanelContainer
var _mode_row: HBoxContainer
var _climate_row: HBoxContainer
var _mode_buttons: Array[Button] = []
## The map display mode stays for the whole session, across games.
static var map_mode: String = ""
var _log_panel: PanelContainer
var _toolbar: Array[Array] = []   # [Button, label key]


func _icon(name: String) -> Texture2D:
	var path: String = "%s/%s.png" % [ICON_DIR, name]
	return load(path) as Texture2D if ResourceLoader.exists(path) else null


## A square icon button with a tooltip.
func _icon_button(row: Container, icon: String, key: String, action: Callable) -> Button:
	var b := UiKit.button("", action)
	b.icon = _icon(icon)
	b.expand_icon = false
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.tooltip_text = Data.t(key)
	b.custom_minimum_size = Vector2(40, 36)
	row.add_child(b)
	return b


func _toolbar_button(row: Container, icon: String, key: String, action: Callable) -> Button:
	var b := UiKit.button(Data.t(key), action)
	b.icon = _icon(icon)
	b.tooltip_text = Data.t(key)
	row.add_child(b)
	_toolbar.append([b, key])
	return b


## Switches the map display mode (see MapOverlay) on the map and the minimap.
func set_map_mode(mode: String) -> void:
	if mode == "climate" and map_mode == "climate" and _climate_row.visible:
		# Pressing Climate again steps through its views.
		var vi: int = MapOverlay.CLIMATE_VIEWS.find(MapOverlay.climate_view)
		MapOverlay.climate_view = MapOverlay.CLIMATE_VIEWS[(vi + 1) % MapOverlay.CLIMATE_VIEWS.size()]
	map_mode = mode
	_climate_row.visible = mode == "climate"
	for k: int in _climate_row.get_child_count():
		var cbtn: Button = _climate_row.get_child(k)
		var on2: bool = MapOverlay.CLIMATE_VIEWS[k] == MapOverlay.climate_view
		cbtn.set_pressed_no_signal(on2)
		cbtn.theme_type_variation = "PrimaryButton" if on2 else ""
	renderer.overlay = mode
	for i: int in _mode_buttons.size():
		var on: bool = MapOverlay.MODES[i] == mode
		_mode_buttons[i].set_pressed_no_signal(on)
		_mode_buttons[i].theme_type_variation = "PrimaryButton" if on else ""
	renderer.queue_redraw()
	minimap.refresh()
	if world.map.in_bounds(renderer.hovered):
		_on_cell_hovered(renderer.hovered)


func set_climate_view(view: String) -> void:
	MapOverlay.climate_view = view
	map_mode = ""
	set_map_mode("climate")


## Fits the HUD to the current logical screen size.
func _layout() -> void:
	if hud == null:
		return
	var size: Vector2 = hud.size
	var narrow: bool = size.x < NARROW_WIDTH
	for entry: Array in _toolbar:
		var b: Button = entry[0]
		b.text = "" if narrow and b.icon != null else Data.t(str(entry[1]))
	_log.custom_minimum_size.x = clampf(size.x * 0.32, 260.0, 460.0)
	_place_log()
	var mw: float = clampf(size.x * 0.17, 200.0, 380.0)
	# The minimap keeps the world's proportions.
	var ws: Vector2 = renderer.world_size()
	var aspect: float = clampf(ws.y / maxf(ws.x, 1.0), 0.3, 1.0) if ws.x > 0.0 else 0.62
	minimap.custom_minimum_size = Vector2(mw, mw * aspect)
	_turn_btn.set_radius(clampf(size.x * 0.042, 46.0, 78.0))
	_tile_panel.visible = _tile_panel.visible and size.x >= 1000.0


func _process(delta: float) -> void:
	if _human_turn_pending and my_turn():
		_human_turn_pending = false
		_on_human_turn()
	if _dirty:
		_dirty = false
		_refresh()
	_place_unit_tip()
	_minimap_timer -= delta
	if _minimap_timer <= 0.0:
		_minimap_timer = 1.0
		minimap.refresh()


func _refresh() -> void:
	_refresh_reach()
	_refresh_status()
	_refresh_log()
	_refresh_unit_panel()
	_refresh_turn_button()
	renderer.selected_unit = selected
	renderer.refresh_state()


## Where the selected unit can go (this turn and next), whom it can attack and,
## for settlers, where a city may be founded.
func _refresh_reach() -> void:
	renderer.reach.clear()
	renderer.targets.clear()
	renderer.sites.clear()
	var u: Unit = world.unit(selected)
	if u == null or u.owner != human or u.moves_left <= 0:
		return
	renderer.reach = Pathfinder.reachable(world, u, 2)
	if world.is_military(u):
		for n: Vector2i in world.map.neighbors(u.cell):
			if world.has_enemy_unit(n, human) or (world.city_at(n) != null and world.player(human).is_at_war(world.city_at(n).owner)):
				renderer.targets[n] = true
	if world.has_ability(u, "found_city"):
		var probe := Unit.new()
		probe.type = u.type
		probe.owner = u.owner
		for c: Vector2i in renderer.reach:
			probe.cell = c
			if world.can_found_city(probe):
				renderer.sites[c] = true
		probe.cell = u.cell
		if world.can_found_city(probe):
			renderer.sites[u.cell] = true


## The top status line: date, treasury, science, research and civic progress,
## faith and government, as icons and bars.
func _refresh_status() -> void:
	var p: Player = world.player(human)
	UiKit.clear(_status)
	# Per-turn totals over all cities.
	var sums: Dictionary = {"science": 0, "culture": 0, "faith": 0}
	var base: Array[Dictionary] = Modifiers.player_effects(world, p)
	for c: City in world.cities_of(human):
		var rep: Dictionary = Economy.compute(world, c, Modifiers.city_effects(world, c, base))
		for k: String in sums:
			sums[k] = int(sums[k]) + int(rep["totals"].get(k, 0))
	var income: int = _income()
	_status.add_child(UiKit.pill(UiKit.yield_icon("science"), "%+d" % int(sums["science"]), "",
		func() -> void: open_tree("techs"), Data.t("pill_science", [int(sums["science"]), p.science_rate])))
	_status.add_child(UiKit.pill(UiKit.yield_icon("culture"), "%+d" % int(sums["culture"]), "",
		func() -> void: open_tree("civics"), Data.t("pill_culture", [int(sums["culture"])]) + "\n" + Data.t("pill_tourism", [Tourism.per_turn(world, human), p.tourism_total, p.culture_total])))
	_status.add_child(UiKit.pill(UiKit.yield_icon("gold"), str(p.gold), "%+d" % income,
		func() -> void: Dialogs.government(self), Data.t("hud_gold", [p.gold, income])))
	_status.add_child(UiKit.pill(UiKit.yield_icon("faith"), str(p.faith), "%+d" % int(sums["faith"]),
		func() -> void: Dialogs.religion(self), Data.t("hud_faith", [p.faith])))
	var gp_best: String = ""
	var gp_frac := -1.0
	for gt: String in GreatPeople.TYPES:
		var fr: float = float(p.gp_points.get(gt, 0)) / float(maxi(1, GreatPeople.cost(world, human, gt)))
		if fr > gp_frac:
			gp_frac = fr
			gp_best = gt
	_status.add_child(UiKit.pill(UiKit.object_icon("units", "great_" + gp_best), "%d%%" % int(gp_frac * 100.0), "",
		func() -> void: Dialogs.great_people(self), Data.t("pill_great_people")))
	var lux: int = Trade.luxury_count(world, human)
	_status.add_child(UiKit.pill(_icon("map_trade"), "%d/%d" % [Trade.routes_of(world, human).size(), Trade.capacity(world, human)], "♦%d" % lux,
		func() -> void: Dialogs.trade(self), Data.t("pill_trade", [Trade.routes_of(world, human).size(), Trade.capacity(world, human), lux])))
	_status.add_child(UiKit.pill(UiKit.object_icon("governments", p.government), Data.name_of("governments", p.government), "",
		func() -> void: Dialogs.government(self), Data.t("pill_government")))
	_status.add_child(_tree_progress("techs", p.research, p.research_progress,
		world.tech_cost(p.research, human) if not p.research.is_empty() else 1, Color("#3a78c8"), "hud_research_none"))
	_status.add_child(_tree_progress("civics", p.civic, p.civic_progress,
		world.civic_cost(p.civic) if not p.civic.is_empty() else 1, Color("#9a4ac0"), "hud_civic_none"))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.add_child(spacer)
	var era_item: Dictionary = world.data.find("eras", world.player(human).era)
	var date := UiKit.label("%s · %s" % [UiKit.year_text(world.year()), Data.t("hud_turn", [world.turn])], 15, Color("#ece2c8"))
	date.tooltip_text = Data.t("hud_era", [Data.text(era_item)])
	date.mouse_filter = Control.MOUSE_FILTER_PASS
	_status.add_child(UiKit.label(Data.text(era_item), 13, Color.html(str(era_item.get("color", "#c0c0c0"))).lightened(0.2)))
	_status.add_child(date)


## Research or civic: icon of the target and a bar, or a red prompt; clicking opens the tree.
func _tree_progress(kind: String, target: String, value: int, cost: int, color: Color, none_key: String) -> Control:
	var b := Button.new()
	b.flat = true
	b.pressed.connect(func() -> void: open_tree(kind))
	var row := UiKit.hbox(4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(row)
	if target.is_empty():
		var l := UiKit.label(Data.t(none_key), 14, Color("#ff8080"))
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(l)
		b.custom_minimum_size = l.get_minimum_size() + Vector2(4, 4)
		return b
	row.add_child(UiKit.icon_rect(UiKit.object_icon(kind, target), 22))
	var bar := UiKit.progress(value, cost, color, "%s %d/%d" % [Data.name_of(kind, target), value, cost], 190, 18)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(bar)
	b.custom_minimum_size = Vector2(220, 24)
	return b


func _income() -> int:
	var total := 0
	var base: Array[Dictionary] = Modifiers.player_effects(world, world.player(human))
	for c: City in world.cities_of(human):
		var rep: Dictionary = Economy.compute(world, c, Modifiers.city_effects(world, c, base))
		total += int(rep["totals"]["gold"])
		for b: String in c.buildings:
			total -= GameData.int_of(world.data.find("buildings", b), "upkeep")
	return total


func _refresh_log() -> void:
	var lines: PackedStringArray = []
	for i: int in range(world.messages.size() - 1, -1, -1):
		var m: Dictionary = world.messages[i]
		if int(m["turn"]) < world.turn - 1:
			break
		if int(m["player"]) != human and int(m["player"]) != -1:
			continue
		lines.append(UiKit.format_message(world, m))
		if lines.size() >= 6:
			break
	_log.text = "\n".join(lines)
	_log.get_parent().visible = not lines.is_empty()
	_place_log.call_deferred()


## Notifications sit in the top-right corner under the bar.
func _place_log() -> void:
	if hud == null or _log_panel == null:
		return
	var w: float = maxf(_log_panel.get_combined_minimum_size().x, _log.custom_minimum_size.x + 16.0)
	_log_panel.position = Vector2(hud.size.x - w - 8.0, _top_panel.size.y + 8.0)


func _refresh_unit_panel() -> void:
	UiKit.clear(_unit_box)
	var u: Unit = world.unit(selected)
	if u == null or u.owner != human:
		var waiting: int = world.units_waiting(human).size()
		_unit_box.add_child(UiKit.label(Data.t("hud_no_units") if waiting == 0 else "", 13, UiKit.MUTED))
		var help := UiKit.label(Data.t("hud_help"), 11, UiKit.MUTED)
		help.autowrap_mode = TextServer.AUTOWRAP_WORD
		help.custom_minimum_size.x = 280
		_unit_box.add_child(help)
		return
	var ud: Dictionary = world.unit_def(u)
	if _max_strength <= 1.0:
		for other: Dictionary in world.data.all("units"):
			_max_strength = maxf(_max_strength, float(maxi(GameData.int_of(other, "attack"), GameData.int_of(other, "defense"))))
	# Card: portrait, name, strength bars, move pips.
	var card := UiKit.hbox(10)
	_unit_box.add_child(card)
	var portrait := PanelContainer.new()
	var pstyle := StyleBoxFlat.new()
	pstyle.bg_color = world.player(u.owner).color
	pstyle.border_color = Color.BLACK
	pstyle.set_border_width_all(2)
	portrait.add_theme_stylebox_override("panel", pstyle)
	portrait.add_child(UiKit.icon_rect(SpriteBank.get_texture("units", u.type), 56))
	portrait.tooltip_text = UiKit.description(ud) + "\n" + Data.t("pedia_hint_click")
	portrait.mouse_default_cursor_shape = Control.CURSOR_HELP
	var utype: String = u.type
	portrait.gui_input.connect(func(ev: InputEvent) -> void:
		var mb := ev as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			open_pedia("units", utype))
	card.add_child(portrait)
	var info := UiKit.vbox(3)
	card.add_child(info)
	var name_line: String = Data.text(ud) + ("  ★ " + Data.t("unit_veteran") if u.veteran else "")
	if not u.title.is_empty():
		name_line = Data.name_of("great_people", u.title)
	info.add_child(UiKit.label(name_line, 16, UiKit.ACCENT))
	if not u.title.is_empty():
		info.add_child(UiKit.label(Data.text(ud), 12, UiKit.MUTED))
	if world.domain_of(u) == "air":
		var fuel: int = u.fuel if u.fuel >= 0 else GameData.int_of(ud, "fuel", 1)
		info.add_child(UiKit.label(Data.t("unit_air_base") if world.is_air_base(u.cell, u.owner, u) else Data.t("unit_fuel", [fuel]), 12,
			UiKit.MUTED if world.is_air_base(u.cell, u.owner, u) else Color("#ffb060")))
	var atk: int = GameData.int_of(ud, "attack")
	var dfn: int = GameData.int_of(ud, "defense")
	info.add_child(UiKit.progress(atk, _max_strength, Color("#c04040"), "%s %d" % [Data.t("word_attack"), atk], 150, 14))
	info.add_child(UiKit.progress(dfn, _max_strength, Color("#4070c0"), "%s %d" % [Data.t("word_defense"), dfn], 150, 14))
	var pips := UiKit.hbox(3)
	var full: int = world.full_moves(u)
	for i: int in full / Unit.MP:
		var left: int = clampi(u.moves_left - i * Unit.MP, 0, Unit.MP)
		var dot := ColorRect.new()
		dot.custom_minimum_size = Vector2(12, 12)
		dot.color = Color("#7cd04a") if left == Unit.MP else (Color("#c0a040") if left > 0 else Color("#303850"))
		pips.add_child(dot)
	info.add_child(pips)
	if u.activity == "build":
		var imp: Dictionary = world.data.find("improvements", u.build_target)
		var turns: int = GameData.int_of(imp, "build_turns")
		_unit_box.add_child(UiKit.progress(u.build_progress, turns, Color("#c08a3a"), Data.t("unit_building", [Data.text(imp), turns - u.build_progress]), 270, 16))
	elif u.fortified or u.activity == "fortify":
		_unit_box.add_child(UiKit.label(Data.t("unit_fortified"), 13, UiKit.MUTED))
	var grid := GridContainer.new()
	grid.columns = 2
	_unit_box.add_child(grid)
	if world.can_found_city(u):
		grid.add_child(UiKit.primary(Data.t("act_found_city"), func() -> void: _act("found")))
	for imp2: Dictionary in world.data.all("improvements"):
		if world.can_build_improvement(u, imp2["id"]):
			var iid: String = imp2["id"]
			var b := UiKit.button(Data.t("act_build", [Data.text(imp2), str(imp2.get("key", ""))]), func() -> void: _act("build:" + iid))
			b.icon = SpriteBank.get_texture("improvements", iid)
			b.expand_icon = false
			grid.add_child(b)
	_extra_unit_actions(u, grid)
	if world.is_military(u) or GameData.int_of(ud, "defense") > 0:
		grid.add_child(UiKit.button(Data.t("act_fortify"), func() -> void: _act("fortify")))
	grid.add_child(UiKit.button(Data.t("act_sentry"), func() -> void: _act("sentry")))
	grid.add_child(UiKit.button(Data.t("act_skip"), func() -> void: _act("skip")))
	grid.add_child(UiKit.button(Data.t("act_disband"), func() -> void: _act("disband")))


## Hook for actions added by later systems (resource survey).
func _extra_unit_actions(u: Unit, grid: GridContainer) -> void:
	if world.has_ability(u, "build_improvements") and u.activity != "auto":
		grid.add_child(UiKit.button(Data.t("act_auto_work") + "  [W]", func() -> void: _act("auto")))
	if world.has_ability(u, "great_person"):
		var ga: String = GreatPeople.action(world, u)
		if not ga.is_empty():
			grid.add_child(UiKit.primary(Data.t(ga) + "  [Y]", func() -> void: _act("great")))
		else:
			var hint := UiKit.label(Data.t("gp_hint_" + GreatPeople.type_of(world, u)), 12, UiKit.MUTED)
			hint.autowrap_mode = TextServer.AUTOWRAP_WORD
			hint.custom_minimum_size.x = 260
			_unit_box.add_child(hint)
	if world.has_ability(u, "trade_route"):
		var prob: String = Trade.route_problem(world, u)
		var tb := UiKit.primary(Data.t("act_trade_route") + "  [T]", func() -> void: _act("trade"))
		tb.disabled = not prob.is_empty()
		if not prob.is_empty():
			tb.tooltip_text = Data.t(prob)
		grid.add_child(tb)
		var best: Array = Trade.best_destination(world, u)
		if not best.is_empty():
			var bc: City = best[0]
			grid.add_child(UiKit.button(Data.t("act_trade_goto", [bc.name, int(best[1])]), func() -> void:
				world.cmd.set_goto(u.id, bc.cell)
				_after_action()))
	var up: String = world.upgrade_target(u)
	if not up.is_empty() and world.owner_at(u.cell) == u.owner:
		var ub := UiKit.button(Data.t("act_upgrade", [Data.name_of("units", up), world.upgrade_cost(u)]) + "  [U]", func() -> void: _act("upgrade"))
		ub.disabled = not world.can_upgrade(u)
		ub.icon = UiKit.object_icon("units", up)
		ub.expand_icon = false
		grid.add_child(ub)
	if Pipelines.can_sabotage(world, u):
		grid.add_child(UiKit.button(Data.t("act_sabotage"), func() -> void: _act("sabotage")))
	if world.can_survey(u):
		var b := UiKit.button(Data.t("act_survey"), func() -> void: _act("survey"))
		b.icon = UiKit.object_icon("techs", "geology")
		b.expand_icon = false
		grid.add_child(b)
	if Automation.can_auto_survey(world, u) and u.activity != Automation.SURVEY:
		grid.add_child(UiKit.button(Data.t("act_auto_survey"), func() -> void: _act("auto_survey")))
	if Automation.can_explore(world, u) and u.activity != Automation.EXPLORE:
		grid.add_child(UiKit.button(Data.t("act_explore") + "  [X]", func() -> void: _act("explore")))
	if Religion.is_religious(world, u):
		_religious_actions(u, grid)
	if world.can_airlift(u):
		grid.add_child(UiKit.button(Data.t("act_airlift"), func() -> void: Dialogs.airlift(self, u.id)))


## Spread, remove heresy and evangelize, with the charges left.
func _religious_actions(u: Unit, grid: GridContainer) -> void:
	_unit_box.add_child(UiKit.label(Data.t("unit_religion", [world.religion_name(u.religion, Data.language), u.charges]), 12, UiKit.MUTED))
	if world.has_ability(u, Religion.ABILITY_SPREAD):
		var sb := UiKit.primary(Data.t("act_spread"), func() -> void: _act("spread"))
		sb.disabled = not Religion.can_spread(world, u)
		var tc: City = Religion.target_city(world, u)
		if tc != null:
			sb.tooltip_text = tc.name
		grid.add_child(sb)
	if world.has_ability(u, Religion.ABILITY_HERESY):
		var hb := UiKit.primary(Data.t("act_remove_heresy"), func() -> void: _act("heresy"))
		hb.disabled = not Religion.can_remove_heresy(world, u)
		grid.add_child(hb)
	if world.has_ability(u, Religion.ABILITY_EVANGELIZE):
		var eb := UiKit.button(Data.t("act_evangelize"), func() -> void: _act("evangelize"))
		eb.disabled = not Religion.can_evangelize(world, u)
		grid.add_child(eb)


# ---------------------------------------------------------------- turn flow

## An automated worker does what the AI's workers do.
func _auto_work(u: Unit) -> void:
	if world.ai == null or world.unit(u.id) == null:
		return
	world.cmd.auto_work(u.id)


## Applies the player preferences that the map shows (Prefs, settings dialog).
func apply_prefs() -> void:
	renderer.show_grid = Prefs.show_grid
	renderer.show_resources = Prefs.show_resources
	renderer.show_yields = Prefs.show_yields
	camera.keyboard_pan = Prefs.keyboard_pan
	renderer.queue_redraw()
	_dirty = true


func _on_human_turn() -> void:
	if Prefs.autosave_due(world.turn):
		world.save_to_file(app.get("AUTOSAVE"))
	for au: Unit in world.units_of(human):
		if au.activity == "auto" and au.moves_left > 0:
			_auto_work(au)
	Advisor.check(self)
	_select_next(Prefs.center_on_unit)
	var p: Player = world.player(human)
	if not _new_era.is_empty():
		Dialogs.era_screen(self, _new_era)
		_new_era = ""
		_discoveries.clear()
		_prompted_research_turn = world.turn
	elif not _discoveries.is_empty():
		var d: Array = _discoveries.pop_back()
		_discoveries.clear()
		Dialogs.discovery(self, str(d[0]), str(d[1]))
		_prompted_research_turn = world.turn
	if p.research.is_empty() and not world.available_techs(human).is_empty() and _prompted_research_turn != world.turn and not world.cities_of(human).is_empty():
		_prompted_research_turn = world.turn
		open_tree("techs")
	var envoy := false
	for from: int in world.peace_offers.keys():
		if int(world.peace_offers[from]) == human:
			Dialogs.peace_offer(self, from)
			envoy = true
	if world.congress.has("session"):
		var ballots: Dictionary = world.congress["session"]["ballots"]
		if not ballots.has(str(human)) or (ballots[str(human)] as Dictionary).is_empty():
			Dialogs.congress(self)
	for oi: int in world.deal_offers.size():
		if int(world.deal_offers[oi]["to"]) == human:
			Dialogs.deal_offer(self, oi)
			envoy = true
			break
	for si: int in world.supply_offers.size():
		if int(world.supply_offers[si]["to"]) == human:
			EnergyScreen.offer(self, si)
			envoy = true
			break
	if envoy:
		# An envoy brings a proposal: a herald's fanfare.
		Sfx.play("envoy")
	for c: City in world.cities_of(human):
		if c.production.is_empty():
			world.message(human, "msg_choose_production", [c.name])
	if world.can_found_religion(human):
		world.message(human, "msg_can_found_religion")
	_dirty = true


func _end_turn() -> void:
	if world.game_over or _busy_label.visible or not my_turn():
		return
	close_dialogs()
	_busy_label.visible = true
	_turn_btn.set_state(TurnButton.State.BUSY, Data.t("turn_busy"))
	await get_tree().process_frame
	await get_tree().process_frame
	Sfx.play("end_turn")
	selected = -1
	if _net() != null:
		_net().end_local_turn()
	else:
		world.end_turn()
	_busy_label.visible = false
	_human_turn_pending = true
	_dirty = true
	minimap.refresh()


## What the turn button does now: the first thing that still needs the
## player, or ending the turn. [state, label, count, target]
func _pending() -> Array:
	var waiting: Array[Unit] = world.units_waiting(human)
	if not waiting.is_empty():
		return [TurnButton.State.UNIT, Data.t("turn_unit"), waiting.size(), null]
	for c: City in world.cities_of(human):
		if c.production.is_empty():
			return [TurnButton.State.CITY, Data.t("turn_city", [c.name]), 0, c]
	var p: Player = world.player(human)
	if p.research.is_empty() and not world.available_techs(human).is_empty() and not world.cities_of(human).is_empty():
		return [TurnButton.State.RESEARCH, Data.t("turn_research"), 0, null]
	return [TurnButton.State.END_TURN, Data.t("turn_end"), 0, null]


func _refresh_turn_button() -> void:
	if _busy_label.visible:
		return
	if _net() != null and not my_turn():
		_turn_btn.set_state(TurnButton.State.BUSY, _net().waiting_text())
		return
	var pend: Array = _pending()
	_turn_btn.set_state(int(pend[0]), str(pend[1]), int(pend[2]))


## The turn button: go to what still needs the player, or end the turn.
func _on_turn_button() -> void:
	if not my_turn():
		return
	var pend: Array = _pending()
	match int(pend[0]):
		TurnButton.State.UNIT:
			var cur: Unit = world.unit(selected)
			if cur != null and cur.owner == human and cur.moves_left > 0 and not cur.done and cur.activity == "":
				camera.center_on_cell(cur.cell)
			else:
				_select_next(true)
		TurnButton.State.CITY:
			var c: City = pend[3]
			camera.center_on_cell(c.cell)
			open_city(c.id)
		TurnButton.State.RESEARCH:
			open_tree("techs")
		_:
			_end_turn()


func _select_next(center: bool) -> void:
	var waiting: Array[Unit] = world.units_waiting(human)
	var cur: Unit = world.unit(selected)
	if cur != null and cur.owner == human and cur.moves_left > 0 and not cur.done and cur.activity == "":
		return
	selected = -1
	if waiting.is_empty():
		renderer.path.clear()
		_dirty = true
		return
	# Prefer the unit closest to the previous selection.
	var best: Unit = waiting[0]
	if cur != null:
		var bd := 1 << 30
		for u: Unit in waiting:
			var d: int = world.map.distance(u.cell, cur.cell)
			if d < bd:
				bd = d
				best = u
	select_unit(best.id, center)


func select_unit(uid: int, center: bool = false) -> void:
	selected = uid
	var u: Unit = world.unit(uid)
	if u != null:
		renderer.selected_cell = Vector2i(-1, -1)
		if center:
			camera.center_on_cell(u.cell)
		Sfx.play("unit_select")
	renderer.path = u.goto_path.duplicate() if u != null else ([] as Array[Vector2i])
	_dirty = true


func _act(action: String) -> void:
	var u: Unit = world.unit(selected)
	if u == null:
		return
	match action:
		"found":
			var c: City = world.cmd.found_city(u.id)
			if c != null:
				open_city(c.id)
		"fortify":
			world.cmd.fortify(u.id)
		"sentry":
			world.cmd.sentry(u.id)
		"skip":
			world.cmd.skip(u.id)
		"disband":
			world.cmd.disband(u.id)
		"upgrade":
			if not world.cmd.upgrade_unit(u.id):
				Sfx.play("error")
		"auto":
			_auto_work(u)
		"great":
			if world.cmd.great_person(u.id):
				Sfx.play("wonder_built")
			else:
				Sfx.play("error")
		"trade":
			if world.cmd.open_route(u.id):
				Sfx.play("city_grows")
			else:
				Sfx.play("error")
		"sabotage":
			if Pipelines.can_sabotage(world, u):
				world.cmd.sabotage(u.id)
				Sfx.play("combat")
			else:
				Sfx.play("error")
		"survey":
			if world.cmd.survey(u.id).is_empty():
				Sfx.play("unit_select")
			else:
				Sfx.play("city_grows")
		"explore":
			if not world.cmd.automate(u.id, Automation.EXPLORE):
				Sfx.play("error")
		"auto_survey":
			if not world.cmd.automate(u.id, Automation.SURVEY):
				Sfx.play("error")
		"spread":
			if world.cmd.spread(u.id):
				Sfx.play("religion_founded")
			else:
				Sfx.play("error")
		"heresy":
			if world.cmd.remove_heresy(u.id):
				Sfx.play("religion_founded")
			else:
				Sfx.play("error")
		"evangelize":
			if world.cmd.evangelize(u.id):
				Sfx.play("religion_founded")
				Dialogs.religion(self)
			else:
				Sfx.play("error")
		_:
			if action.begins_with("build:") and not world.cmd.start_build(u.id, action.substr(6)):
				Sfx.play("error")
	_after_action()


func _after_action() -> void:
	var u: Unit = world.unit(selected)
	if u == null or u.moves_left <= 0 or u.done or u.activity != "":
		if Prefs.auto_select_next:
			_select_next(Prefs.center_on_unit)
		elif u != null and (u.moves_left <= 0 or u.done):
			selected = -1
	_dirty = true
	# Gameplay option: end the turn by itself once nothing needs the player.
	if Prefs.auto_end_turn and dialogs.get_children().is_empty() and int(_pending()[0]) == TurnButton.State.END_TURN:
		_end_turn.call_deferred()


func _move_selected(target: Vector2i) -> void:
	var u: Unit = world.unit(selected)
	if u == null or u.owner != human or world.current_player().id != human:
		return
	var res: String
	if world.can_paradrop(u, target):
		world.cmd.paradrop(u.id, target)
		Sfx.play("unit_move")
		_after_action()
		return
	if world.map.distance(u.cell, target) == 1:
		res = world.cmd.move_unit(u.id, target)
		if res == "blocked" or res == "invalid":
			Sfx.play("error")
	elif not world.cmd.set_goto(u.id, target):
		Sfx.play("error")
	var after: Unit = world.unit(selected)
	if after != null:
		renderer.path = after.goto_path.duplicate()
	_after_action()


# ---------------------------------------------------------------- input

func _on_cell_pressed(cell: Vector2i, button: int) -> void:
	if not dialogs.get_children().is_empty():
		return
	if button == MOUSE_BUTTON_RIGHT:
		_move_selected(cell)
		return
	var city: City = world.city_at(cell)
	if city != null and city.owner == human and not Input.is_key_pressed(KEY_SHIFT):
		open_city(city.id)
		return
	var own: Array[Unit] = []
	for u: Unit in world.units_at(cell):
		if u.owner == human:
			own.append(u)
	if not own.is_empty():
		var idx := 0
		for i: int in own.size():
			if own[i].id == selected:
				idx = (i + 1) % own.size()
		var pick: Unit = own[idx]
		world.cmd.wake(pick.id)
		select_unit(pick.id)
		return
	selected = -1
	renderer.selected_cell = cell
	renderer.path.clear()
	_dirty = true


func _on_cell_hovered(cell: Vector2i) -> void:
	_update_unit_tip(cell)
	UiKit.clear(_tile_box)
	if not world.map.in_bounds(cell) or not world.is_explored(human, cell):
		_tile_panel.visible = false
		return
	var p: Player = world.player(human)
	var y: Dictionary = Economy.tile_yields(world, cell, p, Modifiers.player_effects(world, p))
	_tile_box.add_child(UiKit.icon_rect(SpriteBank.get_texture("terrain", world.map.terrain_at(cell)), 28))
	var name: String = Data.name_of("terrain", world.map.terrain_at(cell))
	var rid: String = _visible_resource(cell)
	if not rid.is_empty():
		_tile_box.add_child(UiKit.icon_rect(SpriteBank.get_texture("resources", rid), 20))
		name += " + " + Data.name_of("resources", rid)
	if world.map.has_river(cell):
		name += " + " + Data.name_of("features", "river")
	for layer: String in world.map.improvements_at(cell):
		name += " + " + Data.name_of("improvements", str(world.map.improvements_at(cell)[layer]))
	var did: String = world.district_id_at(cell)
	if not did.is_empty() and did != "city_center":
		name += " · " + Data.name_of("districts", did)
	var own: int = world.owner_at(cell)
	if own >= 0:
		name += " · " + Data.name_of("civilizations", world.player(own).civ)
	_tile_box.add_child(UiKit.label(name, 13))
	_tile_box.add_child(UiKit.yield_chips(y))
	var nwid: String = NaturalWonders.at(world, cell)
	if not nwid.is_empty():
		var nwl := UiKit.label("★ " + Data.name_of("natural_wonders", nwid), 14, Color("#ffd86b"))
		nwl.tooltip_text = UiKit.description(world.data.find("natural_wonders", nwid))
		nwl.mouse_filter = Control.MOUSE_FILTER_PASS
		_tile_box.add_child(nwl)
	var wcity: City = world.district_city(cell)
	if wcity != null and wcity.wonder_tiles.has(world.map.wrap_cell(cell)):
		_tile_box.add_child(UiKit.label("✦ " + Data.name_of("buildings", str(wcity.wonder_tiles[world.map.wrap_cell(cell)])), 14, Color("#ffd86b")))
	_add_climate_line(cell)
	_add_tile_extras(cell)
	_add_mode_info(cell)
	_preview_path(cell)
	# Battle forecast when the selected unit could attack this cell.
	var u: Unit = world.unit(selected)
	if u != null and world.can_capture_at(u, cell):
		_tile_box.add_child(UiKit.label(Data.t("hud_capture"), 14, Color("#7cd04a")))
	elif u != null and world.is_military(u) and world.has_enemy_unit(cell, human):
		var chance: float = Combat.win_chance(world, u, cell)
		var defender: Unit = Combat.best_defender(world, cell, u)
		var col: Color = Color("#7cd04a") if chance >= 0.6 else (Color("#e0c040") if chance >= 0.4 else Color("#e05050"))
		_tile_box.add_child(UiKit.progress(chance * 100.0, 100.0, col, Data.t("hud_battle_chance", [int(roundf(chance * 100.0)),
			Combat.attack_strength(world, u), Combat.defense_strength(world, defender, u)]), 230, 18))
	_tile_panel.visible = hud.size.x >= 1000.0


## Foreign units on the hovered cell: whose they are (civilization, leader,
## war or peace with us) and which units stand there.
func _update_unit_tip(cell: Vector2i) -> void:
	_unit_tip_cell = cell
	UiKit.clear(_unit_tip_box)
	_unit_tip.visible = false
	if not world.map.in_bounds(cell) or not world.is_visible(human, cell):
		return
	var by_owner: Dictionary = {}   # owner -> { unit type -> count }
	for u: Unit in world.units_at(cell):
		if u.owner == human or u.transport >= 0 or not world.unit_seen_by(u, human):
			continue
		var counts: Dictionary = by_owner.get(u.owner, {})
		counts[u.type] = int(counts.get(u.type, 0)) + 1
		by_owner[u.owner] = counts
	if by_owner.is_empty():
		return
	for pid: int in by_owner:
		var o: Player = world.player(pid)
		var civ: Dictionary = world.data.find("civilizations", o.civ)
		var head := UiKit.hbox(6)
		head.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sw := ColorRect.new()
		sw.color = o.color
		sw.custom_minimum_size = Vector2(12, 12)
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sw.mouse_filter = Control.MOUSE_FILTER_IGNORE
		head.add_child(sw)
		var who: String = Data.text(civ)
		var leader: String = Data.text(civ, "leader") if civ.has("leader") else ""
		if not leader.is_empty() and not o.barbarian:
			who = "%s (%s)" % [who, leader]
		head.add_child(UiKit.label(who, 14, o.color.lightened(0.35)))
		_unit_tip_box.add_child(head)
		var rel: Array = _relation_to(pid)
		_unit_tip_box.add_child(UiKit.label(str(rel[0]), 12, rel[1]))
		var names: PackedStringArray = []
		for t: String in by_owner[pid]:
			var n: int = int(by_owner[pid][t])
			names.append(Data.name_of("units", t) + ("" if n == 1 else " ×%d" % n))
		_unit_tip_box.add_child(UiKit.label(", ".join(names), 12, UiKit.MUTED))
	_unit_tip.reset_size()
	_unit_tip.visible = true
	_place_unit_tip()


## [text, color] of our relation with another player for the unit tooltip.
func _relation_to(pid: int) -> Array:
	var me: Player = world.player(human)
	if world.player(pid).barbarian or me.is_at_war(pid):
		return [Data.t("dip_war"), Color("#ff7060")]
	if not me.met.has(pid):
		return [Data.t("hud_not_met"), UiKit.MUTED]
	if Diplomacy.has_treaty(world, human, pid, "alliance"):
		return [Data.t("dip_item_alliance"), Color("#80c0ff")]
	return [Data.t("dip_peace"), Color("#7cd04a")]


## Keeps the unit tooltip next to the mouse and inside the screen; hides it
## while a dialog is open or the mouse has left the hovered cell.
func _place_unit_tip() -> void:
	if _unit_tip == null or not _unit_tip.visible:
		return
	if dialogs.get_child_count() > 0 or renderer.hovered != _unit_tip_cell:
		_unit_tip.visible = false
		return
	var m: Vector2 = hud.get_local_mouse_position()
	var sz: Vector2 = _unit_tip.get_combined_minimum_size()
	var pos: Vector2 = m + Vector2(18, 18)
	if pos.x + sz.x > hud.size.x - 4.0:
		pos.x = m.x - sz.x - 12.0
	if pos.y + sz.y > hud.size.y - 4.0:
		pos.y = m.y - sz.y - 12.0
	_unit_tip.position = pos.max(Vector2(4, 4))


## Temperature, climate zone and humidity of the tile; in the climate mode
## also what the temperature is made of, soil, fertility and where it drifts.
func _add_climate_line(cell: Vector2i) -> void:
	var t: float = Climate.temperature(world, cell)
	var text: String = Data.t("tile_climate", [Climate.format_temp(t), Data.t("zone_" + Climate.zone_id(world, cell)),
		roundi(Climate.humidity(world, cell))])
	var tl := UiKit.label(text, 12, Climate.temp_color(t).lightened(0.35))
	_tile_box.add_child(tl)
	var parts: PackedStringArray = []
	for p: Array in LivingMap.temp_breakdown(world, cell):
		parts.append("%s %s" % [Data.t("heat_" + str(p[0])), ("%.1f" % float(p[1])) if p[0] == "base" else ("%+.1f" % float(p[1]))])
	tl.tooltip_text = " · ".join(parts)
	tl.mouse_filter = Control.MOUSE_FILTER_PASS
	var m: HexMap = world.map
	var i: int = m.index_of(m.wrap_cell(cell))
	if map_mode == "climate":
		if parts.size() > 1:
			_tile_box.add_child(UiKit.label(" · ".join(parts), 11, UiKit.MUTED))
		if m.has_soils() and not m.soil[i].is_empty():
			_tile_box.add_child(UiKit.label(Data.t("tile_soil", [Data.name_of("soils", m.soil[i]), roundi(m.fertility[i])]), 12,
				Color.html(str(world.data.find("soils", m.soil[i]).get("color", "#c0c0c0"))).lightened(0.4)))
		var f: Array = LivingMap.drift_forecast(world, cell)
		if not f.is_empty():
			_tile_box.add_child(UiKit.label(Data.t("tile_drift", [Data.name_of("terrain", str(f[0])), int(f[1])]), 12, Color("#e8c060")))
	var rip: int = Trade.ripens_in(world, cell)
	if rip >= 0:
		_tile_box.add_child(UiKit.label(Data.t("tile_plantation", [rip]), 12, Color("#a0e070")))
	if world.ash.has(m.wrap_cell(cell)):
		_tile_box.add_child(UiKit.label(Data.t("tile_ash", [int(world.ash[m.wrap_cell(cell)])]), 12, Color("#b0a8a0")))
	if m.volcanoes.has(m.wrap_cell(cell)):
		var v: Dictionary = m.volcanoes[m.wrap_cell(cell)]
		if not world.is_land(cell):
			_tile_box.add_child(UiKit.label(Data.t("tile_volcano_sea"), 12, Color("#e08050")))
		_tile_box.add_child(UiKit.label(Data.t("tile_volcano", [float(v.get("freq", 0)), int(v.get("power", 1))]), 12, Color("#e08050")))
		if world.rumble.has(m.wrap_cell(cell)):
			var seis: bool = world.player(human).knows(str(world.data.rule("living_map.volcanoes.warn_tech", "seismology")))
			_tile_box.add_child(UiKit.label(Data.t("tile_rumble", [int(world.rumble[m.wrap_cell(cell)])]) if seis else Data.t("tile_rumble_smoke"), 12, Color("#ff7050")))


## Extra line in the tile panel for the religion and support map modes.
func _add_mode_info(cell: Vector2i) -> void:
	var c: City = MapOverlay.city_of(world, cell)
	if c == null or not world.is_explored(human, c.cell):
		return
	if map_mode == "religion":
		var rel: String = Data.t("hud_no_religion") if c.religion.is_empty() else world.religion_name(c.religion, Data.language)
		_tile_box.add_child(UiKit.label("%s: %s" % [c.name, rel], 13, MapOverlay.religion_color(world, c.religion) if not c.religion.is_empty() else UiKit.TEXT))
	elif map_mode == "support":
		if world.tile_loyalty.has(cell) and c.owner == human:
			var loy: int = int(world.tile_loyalty[cell])
			var text: String = Data.t("hud_tile_loyalty", [TileLoyalty.population(world, cell), loy])
			var pull: int = int(world.tile_pull.get(cell, -1))
			if pull >= 0:
				text += " · " + Data.t("hud_support_pull", [Data.name_of("civilizations", world.player(pull).civ)])
			var chance: float = TileLoyalty.flip_chance(world, cell)
			if chance > 0.0:
				text += " · " + Data.t("hud_tile_flip", [chance])
			_tile_box.add_child(UiKit.label(text, 13, MapOverlay.support_color(world, loy)))
			return
		_tile_box.add_child(UiKit.progress(float(c.support), 100.0, MapOverlay.support_color(world, c.support),
			Data.t("hud_support", [c.name, c.support]), 200, 18))
		var info: Dictionary = c.support_info
		if not info.is_empty() and int(info.get("strongest_foreign", -1)) >= 0 and c.owner == human:
			var fp: Player = world.player(int(info["strongest_foreign"]))
			_tile_box.add_child(UiKit.label(Data.t("hud_support_pull", [Data.name_of("civilizations", fp.civ)]), 12, fp.color.lightened(0.3)))


## Shows the route to a hovered cell and how many turns it takes.
func _preview_path(cell: Vector2i) -> void:
	var u: Unit = world.unit(selected)
	if u == null or u.owner != human or cell == u.cell or world.map.distance(u.cell, cell) > 30:
		return
	if not u.goto_path.is_empty() and u.goto_path.back() != cell:
		pass
	var path: Array[Vector2i] = Pathfinder.find(world, u, cell, 3000)
	renderer.path = path
	renderer.path_label = str(Pathfinder.path_turns(world, u, path)) if not path.is_empty() else ""
	renderer.queue_redraw()


## The resource the human player knows on a cell ("" when none or undiscovered).
func _visible_resource(cell: Vector2i) -> String:
	return Deposits.visible_resource(world, human, cell)


## Hook for extra tile information added by later systems (deposits).
func _add_tile_extras(cell: Vector2i) -> void:
	var rid: String = _visible_resource(cell)
	if rid.is_empty():
		var p: Player = world.player(human)
		if int(p.surveyed.get(cell, -1)) >= 0:
			_tile_box.add_child(UiKit.label(Data.t("dep_surveyed", [int(p.surveyed[cell])]), 12, UiKit.MUTED))
		return
	var dep: Dictionary = world.data.find("resources", rid).get("deposit", {})
	var depth: int = Deposits.depth_of(world, cell)
	_tile_box.add_child(UiKit.label(Data.t("dep_depth_%d" % clampi(depth, 0, 3)), 12, UiKit.MUTED))
	var amount: int = Deposits.amount_of(world, cell)
	if amount >= 0:
		var mx: int = int((dep.get("amount", {}) as Dictionary).get("max", amount))
		_tile_box.add_child(UiKit.progress(amount, mx, Color("#c0a040"), Data.t("dep_amount", [amount]), 120, 16))
	else:
		_tile_box.add_child(UiKit.label(Data.t("dep_renewable"), 12, Color("#7cd04a")))
	for t: String in Deposits.missing_techs(world, human, cell):
		var need := UiKit.hbox(2)
		need.add_child(UiKit.icon_rect(UiKit.object_icon("techs", t), 18))
		need.add_child(UiKit.label(Data.t("dep_needs", [Data.name_of("techs", t)]), 12, Color("#ff9090")))
		_tile_box.add_child(need)


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.keycode == KEY_ESCAPE:
		if not dialogs.get_children().is_empty():
			close_dialogs()
		else:
			Dialogs.game_menu(self)
		get_viewport().set_input_as_handled()
		return
	if key.keycode == KEY_F1:
		# The Infopedia opens over any screen (city, trees); it closes itself on F1.
		open_pedia()
		get_viewport().set_input_as_handled()
		return
	if not dialogs.get_children().is_empty():
		return
	if key.keycode == KEY_G and (key.ctrl_pressed or key.meta_pressed):
		renderer.show_grid = not renderer.show_grid
		Prefs.show_grid = renderer.show_grid
		Prefs.save()
		renderer.queue_redraw()
		get_viewport().set_input_as_handled()
		return
	var handled := true
	match key.keycode:
		KEY_ENTER, KEY_KP_ENTER:
			# Enter does what the turn button shows; Shift+Enter ends the turn anyway.
			if key.shift_pressed:
				_end_turn()
			else:
				_on_turn_button()
		KEY_SPACE:
			_act("skip")
		KEY_F:
			_act("fortify")
		KEY_S:
			_act("sentry")
		KEY_B:
			_act("found")
		KEY_P:
			_act("survey")
		KEY_U:
			_act("upgrade")
		KEY_T:
			_act("trade")
		KEY_Y:
			_act("great")
		KEY_W:
			_act("auto")
		KEY_X:
			_act("explore")
		KEY_F3:
			EnergyScreen.open(self)
		KEY_N, KEY_TAB:
			var u: Unit = world.unit(selected)
			if u != null:
				world.cmd.pass_turn(u.id)
			_select_next(true)
		KEY_H:
			var u2: Unit = world.unit(selected)
			if u2 != null:
				camera.center_on_cell(u2.cell)
		KEY_F6:
			app.call("save_game", app.get("AUTOSAVE"))
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
			set_map_mode(MapOverlay.MODES[key.keycode - KEY_1])
		_:
			handled = false
			if DIR_KEYS.has(key.keycode) and world.unit(selected) != null:
				var u3: Unit = world.unit(selected)
				_move_selected(world.map.wrap_cell(Hex.neighbor(u3.cell, int(DIR_KEYS[key.keycode]))))
				handled = true
			else:
				# Several improvements share a key (road upgrades): take the first that fits.
				var su: Unit = world.unit(selected)
				for imp: Dictionary in world.data.all("improvements"):
					if su != null and str(imp.get("key", "")) == OS.get_keycode_string(key.keycode) and world.can_build_improvement(su, str(imp["id"])):
						_act("build:" + str(imp["id"]))
						handled = true
						break
	if handled:
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- events

func _on_event(kind: String, info: Dictionary) -> void:
	_dirty = true
	match kind:
		"combat":
			if int(info["attacker_owner"]) == human or int(info["defender_owner"]) == human:
				Sfx.play(UiKit.object_sound(world.data.find("units", str(info["attacker_type"])), "attack", "combat"))
				var lost: bool = (info["winner"] == "attacker" and int(info["defender_owner"]) == human) or (info["winner"] == "defender" and int(info["attacker_owner"]) == human)
				if lost:
					get_tree().create_timer(0.7).timeout.connect(func() -> void: Sfx.play("unit_lost"))
		"unit_moved":
			if int(info["owner"]) == human:
				Sfx.play("unit_move")
		"city_founded":
			if int(info["owner"]) == human:
				Sfx.play("city_founded")
		"city_grew":
			var c: City = world.city(int(info["city"]))
			if c != null and c.owner == human:
				Sfx.play("city_grows")
		"built":
			if int(info["owner"]) == human and info["kind"] != "unit":
				Sfx.play("wonder_built" if bool(info.get("wonder", false)) else "building_built")
		"tech":
			if int(info["player"]) == human:
				Sfx.play("tech_discovered")
				_discoveries.append(["techs", str(info["tech"])])
		"civic":
			if int(info["player"]) == human:
				_discoveries.append(["civics", str(info["civic"])])
		"era":
			if int(info["player"]) == human:
				_new_era = str(info["era"])
				Sfx.music("era_" + str(info["era"]))
		"upgraded":
			if int(info["owner"]) == human:
				Sfx.play("building_built")
		"volcano":
			if info.get("kind", "") == "strong" and world.is_visible(human, info["cell"] as Vector2i):
				Sfx.play("city_captured")
		"terrain_changed", "terraformed", "fire":
			world.map.touch(info["cell"] as Vector2i)
		"city_captured":
			if int(info["from"]) == human or int(info["to"]) == human:
				Sfx.play("city_captured")
		"units_captured":
			if int(info["owner"]) == human:
				Sfx.play("city_grows")
			elif (info["losers"] as Array).has(human):
				Sfx.play("unit_lost")
		"religion_founded":
			if int(info["player"]) == human:
				Sfx.play("religion_founded")
		"war":
			if int(info["a"]) == human or int(info["b"]) == human:
				Sfx.play("war_declared")
		"met":
			if int(info["a"]) == human or int(info["b"]) == human:
				Sfx.play("envoy")
		"airlifted":
			if int(info["owner"]) == human:
				Sfx.play("unit_move")
		"game_over":
			var won: bool = int(info["winner"]) == human
			Sfx.play("game_won" if won else "game_lost")
			Dialogs.end_screen(self)


# ---------------------------------------------------------------- dialogs

func close_dialogs() -> void:
	for c: Node in dialogs.get_children():
		dialogs.remove_child(c)
		c.queue_free()
	_dirty = true


func open_city(cid: int) -> void:
	close_dialogs()
	var cs := CityScreen.new()
	cs.game = self
	cs.city_id = cid
	dialogs.add_child(cs)


## Opens the Infopedia on an entry (or where the player left off), over any open screen.
func open_pedia(type_name: String = "", id: String = "") -> void:
	var old: Node = dialogs.get_node_or_null("Infopedia")
	if old != null:
		dialogs.remove_child(old)
		old.queue_free()
	var p: Player = world.player(human)
	InfopediaScreen.open(dialogs, type_name, id, func(t: String, oid: String) -> String:
		match t:
			"techs":
				return Data.t("pedia_known") if p.techs.has(oid) else ""
			"civics":
				return Data.t("pedia_known") if p.civics.has(oid) else ""
			"governments":
				return Data.t("pedia_current_gov") if p.government == oid else ""
		return "")


func open_tree(kind: String) -> void:
	close_dialogs()
	var ts := TreeScreen.new()
	ts.game = self
	ts.kind = kind
	dialogs.add_child(ts)
