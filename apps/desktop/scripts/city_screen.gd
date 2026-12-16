class_name CityScreen
extends Control
## City management screen: a top-down view of the city and its districts on the
## left, citizens, specialists, yields with full breakdowns and production on the
## right. Clicking a tile toggles a worked tile or places a queued district.

var game: GameScreen
var city_id: int = -1
var view: CityView
var _side: VBoxContainer
var _placing: String = ""
var _placing_kind: String = "district"   # "district" or "building" (a wonder on its own tile)


## Below this logical width the city screen stacks the view above the panels.
const NARROW_WIDTH: float = 1200.0

var _narrow: bool = false


## At or above this logical width production gets its own third column.
const WIDE_WIDTH: float = 1260.0

var _head: HBoxContainer
var _prod: VBoxContainer
var _wide: bool = false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var vp: Vector2 = get_viewport_rect().size
	_narrow = vp.x < NARROW_WIDTH
	_wide = vp.x >= WIDE_WIDTH
	var bg := ColorRect.new()
	bg.color = Color("#0c1022")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 6)
	add_child(margin)
	var root := PanelContainer.new()
	root.theme_type_variation = "GoldPanel"
	margin.add_child(root)
	var outer := UiKit.vbox(8)
	root.add_child(outer)
	_head = UiKit.hbox(10)
	outer.add_child(_head)
	var cols: BoxContainer = UiKit.vbox(8) if _narrow else UiKit.hbox(12)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(cols)
	var view_frame := PanelContainer.new()
	view_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view_frame.size_flags_stretch_ratio = 1.25 if not _narrow else 0.9
	view_frame.custom_minimum_size = Vector2(0, 0) if not _narrow else Vector2(0, vp.y * 0.4)
	cols.add_child(view_frame)
	view = CityView.new()
	view.game = game
	view.city_id = city_id
	view.tile_clicked.connect(_on_tile)
	view_frame.add_child(view)
	_side = _scroll_column(cols)
	_prod = _scroll_column(cols) if _wide else _side
	game.world.changed.connect(_rebuild)
	resized.connect(_on_resized)
	_rebuild()


func _scroll_column(parent: Container) -> VBoxContainer:
	var frame := PanelContainer.new()
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(frame)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	frame.add_child(scroll)
	var box := UiKit.vbox(8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	return box


## Header: previous/next city, the name on a ribbon, size, state, close.
func _fill_head(c: City, rep: Dictionary) -> void:
	UiKit.clear(_head)
	var own: Array[City] = game.world.cities_of(game.human)
	var idx: int = own.find(c)
	var prev_btn := UiKit.button("◀", func() -> void: game.open_city(own[(idx - 1 + own.size()) % own.size()].id))
	prev_btn.disabled = own.size() < 2
	prev_btn.tooltip_text = own[(idx - 1 + own.size()) % own.size()].name
	_head.add_child(prev_btn)
	_head.add_child(UiKit.title(c.name))
	var next_btn := UiKit.button("▶", func() -> void: game.open_city(own[(idx + 1) % own.size()].id))
	next_btn.disabled = own.size() < 2
	next_btn.tooltip_text = own[(idx + 1) % own.size()].name
	_head.add_child(next_btn)
	_head.add_child(UiKit.label(Data.t("city_size", [c.size]), 18))
	if c.has_building(game.world.palace_id()):
		_head.add_child(UiKit.icon_rect(UiKit.object_icon("buildings", game.world.palace_id()), 24))
	if c.disorder or bool(rep["disorder"]):
		_head.add_child(UiKit.label(Data.t("city_disorder"), 18, Color.RED))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_head.add_child(spacer)
	_head.add_child(UiKit.button("✕  " + Data.t("city_close"), game.close_dialogs))


func _on_resized() -> void:
	var w: float = get_viewport_rect().size.x
	if (w < NARROW_WIDTH) != _narrow or (w >= WIDE_WIDTH) != _wide:
		game.open_city.call_deferred(city_id)
	else:
		_rebuild()


## Columns for the yield and specialist grids: fewer on narrow panels.
func _grid_columns() -> int:
	var w: float = _side.size.x if _side.size.x > 0.0 else get_viewport_rect().size.x * (0.4 if not _narrow else 0.9)
	return 4 if w >= 600.0 else 2


func _exit_tree() -> void:
	if game.world.changed.is_connected(_rebuild):
		game.world.changed.disconnect(_rebuild)


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and key.keycode == KEY_ESCAPE:
		if not _placing.is_empty():
			_placing = ""
			view.sites.clear()
			_rebuild()
		else:
			game.close_dialogs()
		get_viewport().set_input_as_handled()


func _city() -> City:
	return game.world.city(city_id)


func _on_tile(cell: Vector2i) -> void:
	var world: World = game.world
	if not _placing.is_empty():
		if view.sites.has(cell):
			_confirm_district(cell)
		else:
			Sfx.play("error")
		return
	if not world.cmd.toggle_worked(city_id, cell):
		Sfx.play("error")


var _popup: Control = null


## A small question next to the chosen tile: build the district here?
func _confirm_district(cell: Vector2i) -> void:
	if _popup != null:
		_popup.queue_free()
	var world: World = game.world
	var p := PanelContainer.new()
	p.theme_type_variation = "DialogPanel"
	var box := UiKit.vbox(6)
	p.add_child(box)
	var pkind: String = _placing_kind
	box.add_child(UiKit.label(Data.t("city_confirm_district", [_item_name(pkind, _placing)]), 14))
	var dy: Dictionary = Economy.district_yields(world, _city(), cell, _placing if pkind == "district" else "wonder")
	box.add_child(UiKit.yield_chips(dy["yields"], true, 13))
	var row := UiKit.hbox(8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var did: String = _placing
	row.add_child(UiKit.primary(Data.t("word_yes"), func() -> void:
		if world.cmd.set_production(city_id, pkind, did, cell):
			_placing = ""
			view.sites.clear()
		else:
			Sfx.play("error")
		p.queue_free()
		_popup = null
		_rebuild(), 90))
	row.add_child(UiKit.button(Data.t("word_no"), func() -> void:
		p.queue_free()
		_popup = null, 90))
	box.add_child(row)
	add_child(p)
	_popup = p
	p.reset_size()
	var pos: Vector2 = get_local_mouse_position() + Vector2(16, 16)
	pos = pos.min(size - p.get_combined_minimum_size() - Vector2(8, 8))
	p.position = pos


## Asks before tearing a building down: upkeep saved, gold back, support lost.
func _confirm_demolish(bid: String) -> void:
	if _popup != null:
		_popup.queue_free()
	var world: World = game.world
	var c: City = _city()
	var bd: Dictionary = world.data.find("buildings", bid)
	var p := PanelContainer.new()
	p.theme_type_variation = "DialogPanel"
	var box := UiKit.vbox(6)
	p.add_child(box)
	box.add_child(UiKit.label(Data.t("city_demolish_q", [Data.name_of("buildings", bid)]), 14))
	box.add_child(UiKit.label(Data.t("city_demolish_info", [GameData.int_of(bd, "upkeep"), Megaprojects.refund(world, bid)]), 12, UiKit.MUTED))
	if Megaprojects.is_megaproject(bd):
		box.add_child(UiKit.label(Data.t("city_demolish_mega", [world.data.rule_int("megaprojects.demolish_support", 10)]), 12, UiKit.MUTED))
	var row := UiKit.hbox(8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var cid: int = c.id
	row.add_child(UiKit.primary(Data.t("word_yes"), func() -> void:
		if world.cmd.demolish(cid, bid):
			Sfx.play("click")
		else:
			Sfx.play("error")
		p.queue_free()
		_popup = null
		_rebuild(), 90))
	row.add_child(UiKit.button(Data.t("word_no"), func() -> void:
		p.queue_free()
		_popup = null, 90))
	box.add_child(row)
	add_child(p)
	_popup = p
	p.reset_size()
	var pos: Vector2 = get_local_mouse_position() + Vector2(16, 16)
	pos = pos.min(size - p.get_combined_minimum_size() - Vector2(8, 8))
	p.position = pos


## "capital, culture city": where a megaproject may stand.
static func mega_sites_text(item: Dictionary) -> String:
	var parts: PackedStringArray = []
	for s: Variant in Megaprojects.sites_of(item):
		parts.append(Data.t("mega_site_" + str(s)))
	return ", ".join(parts)


func _section(text: String) -> void:
	var l := UiKit.label(text, 16, UiKit.ACCENT)
	_side.add_child(l)


func _rebuild() -> void:
	var c: City = _city()
	if c == null or c.owner != game.human:
		game.close_dialogs()
		return
	var world: World = game.world
	var data: GameData = world.data
	var effects: Array[Dictionary] = Modifiers.city_effects(world, c)
	var rep: Dictionary = Economy.compute(world, c, effects)
	view.report = rep
	view.queue_redraw()
	UiKit.clear(_side)
	if _prod != _side:
		UiKit.clear(_prod)
	_fill_head(c, rep)

	# Growth, production and border bars.
	var surplus: int = int(rep["food_surplus"])
	var box: int = int(rep["growth_box"])
	var growth: String
	if surplus < 0:
		growth = Data.t("city_starving")
	elif c.size >= int(rep["housing"]):
		growth = Data.t("city_housing_cap", [int(rep["housing"])])
	elif surplus > 0:
		growth = Data.t("city_growth_in", [ceili(float(box - c.food) / float(surplus))])
	else:
		growth = "—"
	var bars := GridContainer.new()
	bars.columns = 2
	bars.add_theme_constant_override("h_separation", 8)
	_side.add_child(bars)
	bars.add_child(UiKit.icon_rect(UiKit.yield_icon("food"), 20))
	var birth: Dictionary = rep.get("birth", {"pct": 100})
	var food_bar: Control = UiKit.progress(c.food, box, Color("#5aa83a"), "%d/%d (%+d) · %s · %s" % [c.food, box, surplus, growth, Data.t("city_birth", [int(birth["pct"])])], 360, 18)
	if birth.has("policy"):
		food_bar.tooltip_text = Data.t("city_birth_parts", [int(birth["policy"]), int(birth["freedom"]), int(birth["education"]), int(birth["medicine"]), int(birth["wealth"])])
	bars.add_child(food_bar)
	var prod_cost: int = 1
	var prod_name: String = Data.t("city_nothing")
	if not c.production.is_empty():
		prod_cost = Economy.cost_of(world, str(c.production["kind"]), str(c.production["id"]))
		prod_name = _item_name(str(c.production["kind"]), str(c.production["id"]))
	bars.add_child(UiKit.icon_rect(UiKit.yield_icon("shields"), 20))
	bars.add_child(UiKit.progress(c.shields, prod_cost, Color("#c07830"), "%s %d/%d (%+d)" % [prod_name, c.shields, prod_cost, int(rep["shield_surplus"])], 360, 18))
	var thresholds: Array = data.rule("city.border_thresholds", [0])
	var next_border: int = int(thresholds[mini(c.border_radius, thresholds.size() - 1)])
	bars.add_child(UiKit.icon_rect(UiKit.yield_icon("culture"), 20))
	bars.add_child(UiKit.progress(c.culture, maxi(next_border, 1), Color("#9a4ac0"), Data.t("city_culture", [c.culture, c.border_radius]), 360, 18))
	_support_rows(bars, c)

	# Citizens as figures.
	var people := HFlowContainer.new()
	people.add_theme_constant_override("h_separation", 2)
	for mood: String in ["happy", "content", "unhappy"]:
		for i: int in int(rep[mood]):
			var fig := UiKit.icon_rect(load("res://assets/ui/citizens/%s.png" % mood) as Texture2D, 26)
			fig.tooltip_text = Data.t("city_happy", [int(rep["happy"]), int(rep["content"]), int(rep["unhappy"])])
			fig.mouse_filter = Control.MOUSE_FILTER_STOP
			people.add_child(fig)
	for sid0: String in c.specialists:
		for i2: int in int(c.specialists[sid0]):
			var sfig := UiKit.icon_rect(UiKit.object_icon("specialists", sid0), 26)
			sfig.tooltip_text = Data.name_of("specialists", sid0)
			sfig.mouse_filter = Control.MOUSE_FILTER_STOP
			people.add_child(sfig)
	_side.add_child(people)
	var rel_text: String = Data.t("city_religion", [world.religion_name(c.religion, Data.language)]) if not c.religion.is_empty() else Data.t("city_no_religion")
	_side.add_child(UiKit.label(rel_text, 13, UiKit.MUTED))
	var pw: Array = world.city_power(c)
	if int(pw[0]) > 0 or int(pw[1]) > 0:
		var ok: bool = int(pw[0]) >= int(pw[1])
		_side.add_child(UiKit.label(Data.t("city_power", [int(pw[0]), int(pw[1])]) + ("" if ok else "  " + Data.t("city_power_short")), 13,
			Color("#e8d040") if ok else Color("#ff8060")))
	# Manufactured resources this city makes (core/industry.gd).
	for f: Dictionary in Industry.city_plants(world, c):
		var bname: String = Data.name_of("buildings", str(f["building"]))
		var pline: Label
		if int(f["amount"]) > 0:
			pline = UiKit.label(Data.t("city_plant_ok", [bname, Data.name_of("resources", str(f["resource"])), int(f["amount"])]), 13, Color("#80d0a0"))
		else:
			var need: PackedStringArray = []
			for rid: String in f["missing"]:
				need.append(Data.name_of("resources", rid))
			pline = UiKit.label(Data.t("city_plant_idle", [bname, ", ".join(need)]), 13, Color("#ff8060"))
		if not bool(f["powered"]):
			pline.tooltip_text = Data.t("city_plant_power")
			pline.mouse_filter = Control.MOUSE_FILTER_STOP
		_side.add_child(pline)

	# Yields: icon, number and a bar per yield; hover for the breakdown.
	_section(Data.t("city_yields"))
	var ygrid := GridContainer.new()
	ygrid.columns = _grid_columns()
	ygrid.add_theme_constant_override("h_separation", 14)
	_side.add_child(ygrid)
	var top_value: float = 1.0
	for y0: String in Economy.ALL_YIELDS:
		top_value = maxf(top_value, float(int(rep["totals"][y0])))
	for y: String in Economy.ALL_YIELDS:
		var value: int = int(rep["totals"][y])
		if y == "food":
			value = surplus
		elif y == "shields":
			value = int(rep["shield_surplus"])
		var cell := UiKit.hbox(4)
		cell.add_child(UiKit.icon_rect(UiKit.yield_icon(y), 18))
		cell.add_child(UiKit.progress(maxf(0.0, float(value)), top_value, Color(UiKit.yield_color(y)).darkened(0.25), "%s %+d" % [Data.t("yield_" + y), value], 130, 16))
		cell.tooltip_text = _breakdown(rep, y)
		cell.mouse_filter = Control.MOUSE_FILTER_STOP
		ygrid.add_child(cell)

	# Specialists.
	_section(Data.t("city_specialists"))
	var slots: Dictionary = Economy.specialist_slots(world, c)
	var spgrid := GridContainer.new()
	spgrid.columns = 5
	_side.add_child(spgrid)
	for sp: Dictionary in data.all("specialists"):
		var sid: String = sp["id"]
		var cap: int = int(slots.get(sid, 0))
		var have: int = int(c.specialists.get(sid, 0))
		if cap <= 0 and have <= 0:
			continue
		spgrid.add_child(UiKit.icon_rect(UiKit.object_icon("specialists", sid), 22))
		var lbl := UiKit.label("%s %d/%s" % [Data.text(sp), have, "∞" if cap >= 999 else str(cap)])
		lbl.custom_minimum_size.x = 150
		spgrid.add_child(lbl)
		spgrid.add_child(UiKit.button("−", func() -> void:
			if not world.cmd.change_specialist(city_id, sid, -1):
				Sfx.play("error")))
		spgrid.add_child(UiKit.button("+", func() -> void:
			if not world.cmd.change_specialist(city_id, sid, 1):
				Sfx.play("error")))
		spgrid.add_child(UiKit.yield_chips(sp.get("yields", {}), true, 12))
	var auto := CheckBox.new()
	auto.text = Data.t("city_auto_assign")
	auto.button_pressed = c.auto_assign
	auto.toggled.connect(func(on: bool) -> void: world.cmd.set_auto_assign(city_id, on))
	_side.add_child(auto)
	_side.add_child(UiKit.label(Data.t("city_worked_hint"), 12, UiKit.MUTED))

	# Production: buy buttons and card lists with icons (own column on wide screens).
	var info_box: VBoxContainer = _side
	_side = _prod
	_section(Data.t("city_production"))
	if not c.production.is_empty():
		var id: String = c.production["id"]
		var row := UiKit.hbox(8)
		var price: int = Economy.buy_cost(world, c)
		var buy := UiKit.primary(Data.t("city_buy", [price]), func() -> void:
			if not world.cmd.buy_production(city_id):
				Sfx.play("error"))
		buy.icon = UiKit.yield_icon("gold")
		buy.disabled = price <= 0 or world.player(c.owner).gold < price or bool(data.find("buildings", id).get("wonder", false))
		row.add_child(buy)
		var fprice: int = world.faith_price(city_id)
		if fprice > 0:
			var fbuy := UiKit.button(Data.t("city_buy_faith", [fprice]), func() -> void:
				if not world.cmd.buy_with_faith(city_id):
					Sfx.play("error"))
			fbuy.icon = UiKit.yield_icon("faith")
			fbuy.disabled = world.player(c.owner).faith < fprice
			row.add_child(fbuy)
		_side.add_child(row)
	# Religious units for faith (missionary, inquisitor, prophet).
	var frow := UiKit.hbox(6)
	for fu: Dictionary in Religion.faith_units(world, city_id):
		var fuid: String = str(fu["id"])
		var fb := UiKit.button(Data.t("rel_buy_unit", [Data.name_of("units", fuid), int(fu["faith"])]), func() -> void:
			if world.cmd.buy_religious_unit(city_id, fuid) == null:
				Sfx.play("error")
			else:
				Sfx.play("religion_founded"))
		fb.icon = UiKit.yield_icon("faith")
		fb.disabled = not Religion.can_buy(world, city_id, fuid)
		frow.add_child(fb)
	if frow.get_child_count() > 0:
		_side.add_child(frow)
	if not _placing.is_empty():
		_side.add_child(UiKit.label(Data.t("city_place_district", [_item_name(_placing_kind, _placing)]), 14, UiKit.ACCENT))
	var tabs := TabContainer.new()
	tabs.custom_minimum_size = Vector2(0, clampf(get_viewport_rect().size.y * (0.6 if _wide else 0.42), 220.0, 900.0))
	_side.add_child(tabs)
	var per_turn: int = maxi(1, int(rep["shield_surplus"]))
	for kind2: String in ["unit", "district", "building"]:
		var list := UiKit.vbox(3)
		list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var sc := ScrollContainer.new()
		sc.name = {"unit": Data.t("city_tab_units"), "district": Data.t("city_tab_districts"), "building": Data.t("city_tab_buildings")}[kind2]
		sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		sc.add_child(list)
		tabs.add_child(sc)
		var type_name: String = {"unit": "units", "building": "buildings", "district": "districts"}[kind2]
		for opt: Dictionary in world.production_options(c):
			if opt["kind"] != kind2:
				continue
			var oid: String = opt["id"]
			var item: Dictionary = data.find(type_name, oid)
			var ocost: int = Economy.cost_of(world, kind2, oid)
			var oturns: int = ceili(float(maxi(0, ocost - c.shields)) / float(per_turn))
			var card := UiKit.card_row(UiKit.object_icon(type_name, oid), _item_name(kind2, oid), _item_detail(kind2, item),
				Data.t("city_card_cost", [ocost, oturns]), func() -> void: _choose(kind2, oid), 34)
			var desc: String = UiKit.description(item)
			card.tooltip_text = (desc + "\n" if not desc.is_empty() else "") + _item_tooltip(kind2, oid)
			if bd_tile(data, kind2, oid):
				card.tooltip_text += "\n" + Data.t("rule_where", [UiKit.tile_rule_text(item["tile"])])
			if kind2 == "building" and Megaprojects.is_megaproject(item):
				card.tooltip_text += "\n" + Data.t("mega_sites", [mega_sites_text(item)])
			card.tooltip_text += "\n" + Data.t("pedia_hint_rmb")
			_pedia_on_right_click(card, type_name, oid)
			if c.production.get("id", "") == oid:
				card.add_theme_stylebox_override("normal", UiKit.frame_box("card_selected", 7))
			list.add_child(card)
		if kind2 == "building":
			# Wonders known but without a fitting tile: shown greyed with the reason.
			for wid: String in world.wonders_without_site(c):
				var witem: Dictionary = data.find("buildings", wid)
				var wl := UiKit.label(Data.t("rule_no_site", [Data.name_of("buildings", wid), UiKit.tile_rule_text(witem["tile"])]), 12, UiKit.MUTED)
				wl.autowrap_mode = TextServer.AUTOWRAP_WORD
				wl.custom_minimum_size.x = 300
				list.add_child(wl)
			# Megaprojects known but not for this city: greyed with the reason.
			var mega_rows: Array[Dictionary] = Megaprojects.options(world, c)
			if not mega_rows.is_empty():
				var kinds: PackedStringArray = []
				for k: String in Megaprojects.city_kinds(world, c):
					kinds.append(Data.t("mega_site_" + k))
				var ml := UiKit.label("%s · %s" % [Data.t("city_megaprojects"), Data.t("mega_city_kinds", [", ".join(kinds) if not kinds.is_empty() else Data.t("mega_city_plain")])], 12, UiKit.ACCENT)
				ml.autowrap_mode = TextServer.AUTOWRAP_WORD
				ml.custom_minimum_size.x = 300
				list.add_child(ml)
			for mo: Dictionary in mega_rows:
				if str(mo["problem"]).is_empty():
					continue
				var ml2 := UiKit.label("%s: %s" % [Data.name_of("buildings", str(mo["id"])), Data.t(str(mo["problem"]))], 12, UiKit.MUTED)
				ml2.autowrap_mode = TextServer.AUTOWRAP_WORD
				ml2.custom_minimum_size.x = 300
				list.add_child(ml2)
	tabs.current_tab = 1 if c.production.get("kind", "") == "district" else (2 if c.production.get("kind", "") == "building" else 0)

	# The queue: what comes after the current item (Shift+click adds).
	if not c.queue.is_empty():
		_section(Data.t("city_queue"))
		for qi: int in c.queue.size():
			var q: Dictionary = c.queue[qi]
			var qrow := UiKit.hbox(6)
			qrow.add_child(UiKit.icon_rect(UiKit.object_icon({"unit": "units", "building": "buildings", "district": "districts"}[q["kind"]], str(q["id"])), 22))
			qrow.add_child(UiKit.label("%d. %s" % [qi + 1, _item_name(str(q["kind"]), str(q["id"]))], 13))
			var idx: int = qi
			qrow.add_child(UiKit.button("×", func() -> void:
				game.world.cmd.dequeue(c.id, idx)
				_rebuild()))
			_side.add_child(qrow)
	_side.add_child(UiKit.label(Data.t("city_queue_hint"), 11, UiKit.MUTED))

	# Districts with their buildings as icons.
	_section(Data.t("city_districts"))
	var groups: Dictionary = {"city_center": []}
	for dc: Vector2i in c.districts:
		groups[c.districts[dc]] = []
	for bid: String in c.buildings:
		var did: String = str(data.find("buildings", bid).get("district", "city_center"))
		var list2: Array = groups.get(did, [])
		list2.append(bid)
		groups[did] = list2
	for did2: String in groups:
		var drow := UiKit.hbox(6)
		drow.add_child(UiKit.icon_rect(UiKit.object_icon("districts", did2), 26))
		var dl := UiKit.label(Data.name_of("districts", did2), 13)
		dl.custom_minimum_size.x = 170
		drow.add_child(dl)
		for bid2: String in groups[did2]:
			var bicon := UiKit.icon_rect(UiKit.object_icon("buildings", bid2), 24)
			bicon.tooltip_text = Data.name_of("buildings", bid2)
			bicon.mouse_filter = Control.MOUSE_FILTER_STOP
			if Megaprojects.demolish_problem(world, c, bid2).is_empty():
				# Left click: demolish to save the upkeep.
				bicon.tooltip_text += "\n" + Data.t("city_demolish_tip")
				bicon.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
				var dbid: String = bid2
				bicon.gui_input.connect(func(ev: InputEvent) -> void:
					if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
						_confirm_demolish(dbid))
			elif not Megaprojects.needed_by(world, c, bid2).is_empty():
				bicon.tooltip_text += "\n" + Data.t("demolish_needed", [Data.name_of("buildings", Megaprojects.needed_by(world, c, bid2))])
			drow.add_child(bicon)
		_side.add_child(drow)

	_side = info_box
	# Units in the city.
	var here: Array[Unit] = world.units_at(c.cell)
	if not here.is_empty():
		var urow := HFlowContainer.new()
		for u: Unit in here:
			if u.owner != game.human:
				continue
			var uid: int = u.id
			var ub := UiKit.button(Data.name_of("units", u.type), func() -> void:
				game.world.cmd.activate(uid)
				game.close_dialogs()
				game.select_unit(uid))
			ub.icon = SpriteBank.get_texture("units", u.type)
			urow.add_child(ub)
		_side.add_child(urow)


## The second line of a production card: what the item gives.
## State support: a bar toward its target with the breakdown as a tooltip, and
## a strip showing whose culture and religion reach the city.
func _support_rows(bars: GridContainer, c: City) -> void:
	var world: World = game.world
	var info: Dictionary = c.support_info if not c.support_info.is_empty() else Support.preview(world, c)
	var t: int = int(info.get("target", c.support))
	var arrow: String = "↑" if t > c.support else ("↓" if t < c.support else "=")
	var icon := UiKit.icon_rect(load("res://assets/ui/icons/map_support.png") as Texture2D, 20)
	bars.add_child(icon)
	var bar := UiKit.progress(c.support, 100, MapOverlay.support_color(world, c.support),
		Data.t("city_support", [c.support, arrow, t]), 360, 18)
	var tip: PackedStringArray = [Data.t("city_support_title")]
	for part: Array in [["share", "sup_share"], ["happiness", "sup_happiness"], ["neighbors", "sup_neighbors"],
			["religion", "sup_religion"], ["capital", "sup_capital"], ["garrison", "sup_garrison"], ["effects", "sup_effects"]]:
		var v: int = int(roundf(float(info.get(part[0], 0.0))))
		if v != 0 or part[0] == "share":
			tip.append("%s: %+d" % [Data.t(str(part[1])), v])
	var pct: int = Support.yield_pct(world, c)
	if pct != 0:
		tip.append(Data.t("sup_yields", [pct]))
	bar.tooltip_text = "\n".join(tip)
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	bars.add_child(bar)
	# Influence strip: own culture, own religion, then each foreign player.
	var parts: Array = []   # [value, color, label]
	var own_col: Color = world.player(c.owner).color
	parts.append([float(info.get("own_culture", 0.0)), own_col, Data.t("sup_own_culture")])
	parts.append([float(info.get("own_religion", 0.0)), own_col.lightened(0.35), Data.t("sup_own_religion")])
	var foreign: Dictionary = info.get("foreign", {})
	for pid: int in foreign:
		parts.append([float(foreign[pid]), world.player(pid).color.darkened(0.1), Data.name_of("civilizations", world.player(pid).civ)])
	var total := 0.0
	for p0: Array in parts:
		total += float(p0[0])
	bars.add_child(Control.new())
	var strip := Control.new()
	strip.custom_minimum_size = Vector2(360, 12)
	strip.mouse_filter = Control.MOUSE_FILTER_STOP
	var lines: PackedStringArray = [Data.t("sup_influence") + ":"]
	for p1: Array in parts:
		if float(p1[0]) > 0.0:
			lines.append("%s: %d%%" % [str(p1[2]), int(roundf(100.0 * float(p1[0]) / maxf(total, 0.001)))])
	strip.tooltip_text = "\n".join(lines) if lines.size() > 1 else Data.t("sup_no_influence")
	strip.draw.connect(func() -> void:
		var r := Rect2(Vector2.ZERO, strip.size)
		strip.draw_rect(r, Color(0, 0, 0, 0.6))
		if total <= 0.0:
			return
		var x := 1.0
		var w: float = r.size.x - 2.0
		for p2: Array in parts:
			var seg: float = w * float(p2[0]) / total
			if seg >= 0.5:
				strip.draw_rect(Rect2(x, 1, seg, r.size.y - 2), p2[1] as Color)
				x += seg
		strip.draw_rect(r, Color(0.6, 0.6, 0.7), false, 1.0))
	bars.add_child(strip)


func _item_detail(kind: String, item: Dictionary) -> Control:
	match kind:
		"unit":
			var row := UiKit.hbox(8)
			row.add_child(UiKit.label("%s %d · %s %d · %s %d" % [Data.t("word_attack"), GameData.int_of(item, "attack"),
				Data.t("word_defense"), GameData.int_of(item, "defense"), Data.t("word_moves"), GameData.int_of(item, "moves")], 12, UiKit.MUTED))
			return row
		"district":
			return UiKit.yield_chips(item.get("yields", {}), true, 12)
	if Megaprojects.is_megaproject(item):
		# No profit: culture, content and support, so say all of it.
		var ml := UiKit.label("%s · %s" % [Data.t("mega_word"), Dialogs._effects_line(item)], 12, UiKit.MUTED)
		ml.clip_text = true
		ml.custom_minimum_size.x = 200
		return ml
	var yields: Dictionary = {}
	for e: Dictionary in item.get("effects", []):
		if e.get("kind", "") == "yield_flat":
			yields[e["yield"]] = int(yields.get(e["yield"], 0)) + int(e["value"])
	if not yields.is_empty():
		return UiKit.yield_chips(yields, true, 12)
	var l := UiKit.label(Dialogs._effects_line(item), 12, UiKit.MUTED)
	l.clip_text = true
	l.custom_minimum_size.x = 200
	return l


func _choose(kind: String, id: String) -> void:
	var world: World = game.world
	if Input.is_key_pressed(KEY_SHIFT) and kind != "district" and not world.needs_tile(kind, id):
		if not world.cmd.enqueue(city_id, kind, id):
			Sfx.play("error")
		return
	if kind == "district" or world.needs_tile(kind, id):
		_placing = id
		_placing_kind = kind
		view.sites = world.district_sites(_city(), id) if kind == "district" else world.wonder_sites(_city(), id)
		view.site_yields.clear()
		for cell: Vector2i in view.sites:
			view.site_yields[cell] = Economy.district_yields(world, _city(), cell, id if kind == "district" else "wonder")["yields"]
		_rebuild()
		return
	if not world.cmd.set_production(city_id, kind, id):
		Sfx.play("error")


func _item_name(kind: String, id: String) -> String:
	return Data.name_of({"unit": "units", "building": "buildings", "district": "districts"}[kind], id)


func _item_tooltip(kind: String, id: String) -> String:
	var data: GameData = game.world.data
	match kind:
		"unit":
			var ud: Dictionary = data.find("units", id)
			return "%s · %s" % [Data.t("unit_stats", [GameData.int_of(ud, "attack"), GameData.int_of(ud, "defense")]), Data.t("unit_moves", [str(GameData.int_of(ud, "moves")), GameData.int_of(ud, "moves")])]
		"building":
			return Dialogs._effects_line(data.find("buildings", id))
		"district":
			var dd: Dictionary = data.find("districts", id)
			var parts: PackedStringArray = []
			for y: String in (dd.get("yields", {}) as Dictionary):
				parts.append("+%d %s" % [int(dd["yields"][y]), Data.t("yield_" + y)])
			var eff: String = Dialogs._effects_line(dd)
			if not eff.is_empty():
				parts.append(eff)
			return ", ".join(parts)
	return ""


func _breakdown(rep: Dictionary, y: String) -> String:
	var lines: PackedStringArray = [Data.t("yield_" + y)]
	for b: Array in rep["breakdown"]:
		if b[0] != y:
			continue
		var detail: String = str(b[2])
		if detail.contains(":"):
			var parts: PackedStringArray = detail.split(":")
			detail = Data.name_of(parts[0], parts[1])
		elif game.world.data.has_item("districts", detail):
			detail = Data.name_of("districts", detail)
		elif game.world.data.has_item("specialists", detail):
			detail = Data.name_of("specialists", detail)
		lines.append("%+d  %s %s" % [int(b[3]), Data.t(str(b[1])), detail])
	return "\n".join(lines)


static func bd_tile(data: GameData, kind: String, id: String) -> bool:
	return kind == "building" and data.find("buildings", id).has("tile")


## Right click on a control opens the Infopedia article of the object.
func _pedia_on_right_click(c: Control, type_name: String, oid: String) -> void:
	c.gui_input.connect(func(ev: InputEvent) -> void:
		var mb := ev as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			game.open_pedia(type_name, oid)
			c.accept_event())
