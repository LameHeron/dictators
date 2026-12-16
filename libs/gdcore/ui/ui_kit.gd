class_name UiKit
extends RefCounted
## Shared UI helpers (game and map editor): theme, panels, buttons,
## labels, and localization of log messages. Needs the "Data" autoload.

const BG := Color("#1b2142")
const BG_DARK := Color("#10142a")
const BORDER := Color("#8b9bd6")
const ACCENT := Color("#ffd86b")
const TEXT := Color("#f2f2f2")
const MUTED := Color("#a8b0cc")


const FRAME_DIR: String = "res://assets/ui/frames"
const YIELD_DIR: String = "res://assets/ui/yields"

static var _margins: Dictionary = {}
static var _yield_icons: Dictionary = {}


## A 9-slice style box from assets/ui/frames (made by tools/gen_ui.py), or a flat
## fallback when the art is missing.
static func frame_box(name: String, content: float = 8.0, fallback: Color = BG) -> StyleBox:
	var path: String = "%s/%s.png" % [FRAME_DIR, name]
	if not ResourceLoader.exists(path):
		var flat := StyleBoxFlat.new()
		flat.bg_color = fallback
		flat.border_color = BORDER
		flat.set_border_width_all(1)
		flat.set_content_margin_all(content)
		return flat
	if _margins.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FRAME_DIR + "/margins.json"))
		_margins = parsed if parsed is Dictionary else {}
	var box := StyleBoxTexture.new()
	box.texture = load(path) as Texture2D
	box.set_texture_margin_all(float(_margins.get(name, 6)))
	box.set_content_margin_all(content)
	box.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	box.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	return box


static func make_theme() -> Theme:
	var th := Theme.new()
	th.default_font_size = 14
	th.set_stylebox("panel", "PanelContainer", frame_box("panel", 8))
	th.set_stylebox("panel", "Panel", frame_box("panel", 8))
	# Variations: DialogPanel, GoldPanel, Ribbon (PanelContainer); PrimaryButton, CardButton (Button).
	for v: Array in [["DialogPanel", "dialog", 16], ["GoldPanel", "gold", 16], ["Ribbon", "ribbon", 4]]:
		th.set_type_variation(v[0], "PanelContainer")
		th.set_stylebox("panel", v[0], frame_box(v[1], v[2]))
	th.get_stylebox("panel", "Ribbon").set_content_margin(SIDE_LEFT, 22)
	th.get_stylebox("panel", "Ribbon").set_content_margin(SIDE_RIGHT, 22)
	_button_styles(th, "Button", "button", "button_hover", "button_pressed", "button_disabled")
	th.set_type_variation("PrimaryButton", "Button")
	_button_styles(th, "PrimaryButton", "button_primary", "button_primary_hover", "button_primary_pressed", "button_disabled")
	th.set_color("font_color", "PrimaryButton", Color("#fff6dc"))
	th.set_color("font_hover_color", "PrimaryButton", Color.WHITE)
	th.set_color("font_pressed_color", "PrimaryButton", Color("#fff6dc"))
	th.set_color("font_outline_color", "PrimaryButton", Color("#3a2808"))
	th.set_constant("outline_size", "PrimaryButton", 3)
	# Buttons: warm parchment-white letters, slightly spaced, like engraved plates.
	var spaced := FontVariation.new()
	spaced.base_font = ThemeDB.fallback_font
	spaced.spacing_glyph = 1
	th.set_font("font", "Button", spaced)
	th.set_color("font_color", "Button", Color("#ece2c8"))
	th.set_color("font_hover_color", "Button", Color("#fff6dc"))
	th.set_color("font_pressed_color", "Button", Color("#ffe08a"))
	# Pills of the top bar: rounded dark capsules that light up on hover.
	th.set_type_variation("PillButton", "Button")
	for st: Array in [["normal", Color("#0e1124"), Color("#3a3f66")], ["hover", Color("#1a1f3c"), Color("#c09a4a")],
			["pressed", Color("#090b18"), Color("#ffe08a")], ["focus", Color(0, 0, 0, 0), Color(0, 0, 0, 0)]]:
		var pill := StyleBoxFlat.new()
		pill.bg_color = st[1]
		pill.border_color = st[2]
		pill.set_border_width_all(1 if st[0] != "focus" else 0)
		pill.set_corner_radius_all(11)
		pill.content_margin_left = 8
		pill.content_margin_right = 10
		pill.content_margin_top = 2
		pill.content_margin_bottom = 2
		th.set_stylebox(st[0], "PillButton", pill)
	th.set_type_variation("CardButton", "Button")
	_button_styles(th, "CardButton", "card", "card_hover", "card_selected", "card")
	th.set_color("font_hover_color", "Button", Color.WHITE)
	th.set_color("font_disabled_color", "Button", Color("#6a7090"))
	th.set_color("font_color", "Label", TEXT)
	th.set_color("default_color", "RichTextLabel", TEXT)
	th.set_stylebox("panel", "TooltipPanel", frame_box("dialog", 10))
	th.set_color("font_color", "TooltipLabel", TEXT)
	th.set_stylebox("tab_selected", "TabContainer", frame_box("button_primary", 6))
	th.set_stylebox("tab_unselected", "TabContainer", frame_box("button", 6))
	th.set_stylebox("tab_hovered", "TabContainer", frame_box("button_hover", 6))
	th.set_stylebox("panel", "TabContainer", frame_box("panel", 6))
	th.set_color("font_selected_color", "TabContainer", Color("#1a1206"))
	th.set_stylebox("background", "ProgressBar", frame_box("bar_bg", 0))
	var fill := StyleBoxFlat.new()
	fill.bg_color = ACCENT
	th.set_stylebox("fill", "ProgressBar", fill)
	th.set_stylebox("normal", "LineEdit", frame_box("bar_bg", 6))
	return th


static func _button_styles(th: Theme, type: String, normal: String, hover: String, pressed: String, disabled: String) -> void:
	th.set_stylebox("normal", type, frame_box(normal, 7))
	th.set_stylebox("hover", type, frame_box(hover, 7))
	th.set_stylebox("pressed", type, frame_box(pressed, 7))
	th.set_stylebox("disabled", type, frame_box(disabled, 7))
	th.set_stylebox("focus", type, StyleBoxEmpty.new())
	th.set_stylebox("hover_pressed", type, frame_box(pressed, 7))


## A menu button: capital letters, full width.
static func menu_button(text: String, action: Callable) -> Button:
	var b := button(text.to_upper(), action)
	b.custom_minimum_size.y = 40
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return b


## An ornamental gold divider between groups of buttons.
static func divider() -> Control:
	var path: String = FRAME_DIR + "/divider.png"
	var tr := TextureRect.new()
	if ResourceLoader.exists(path):
		tr.texture = load(path) as Texture2D
	tr.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tr.custom_minimum_size = Vector2(0, 22)
	return tr


## A clickable capsule for the top bar: icon, value and a smaller per-turn
## change colored by its sign.
static func pill(icon: Texture2D, value: String, delta: String, action: Callable, tip: String = "") -> Button:
	var b := Button.new()
	b.theme_type_variation = "PillButton"
	b.tooltip_text = tip
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.pressed.connect(action)
	var row := hbox(4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	b.add_child(row)
	if icon != null:
		var ir := icon_rect(icon, 18)
		ir.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(ir)
	var v := label(value, 15, Color.WHITE)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(v)
	if not delta.is_empty():
		var d := label(delta, 11, Color("#8fe07a") if not delta.begins_with("-") else Color("#ff8a7a"))
		d.mouse_filter = Control.MOUSE_FILTER_IGNORE
		d.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		row.add_child(d)
	# The row is not laid out yet: measure the text to size the button.
	var f: Font = ThemeDB.fallback_font
	var w: float = 18.0 + (22.0 if icon != null else 0.0) + f.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	if not delta.is_empty():
		w += 4.0 + f.get_string_size(delta, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
	b.custom_minimum_size = Vector2(w, 26.0)
	return b


## Icon of a yield (food, shields, trade, science, gold, culture, faith, luxury).
static func yield_icon(y: String) -> Texture2D:
	if not _yield_icons.has(y):
		var path: String = "%s/%s.png" % [YIELD_DIR, y]
		_yield_icons[y] = load(path) as Texture2D if ResourceLoader.exists(path) else null
	return _yield_icons[y]


const YIELD_ORDER: Array[String] = ["food", "shields", "trade", "science", "gold", "culture", "faith", "luxury"]


## Draws a tile's yields as a row of yield icons on a dark plate centered at
## `center` on canvas item `ci` (call from its _draw). A yield of 1-3 repeats
## its icon, larger ones show one icon and the number. A row wider than
## `max_width` wraps into two. Returns the plate's rect.
static func draw_yield_row(ci: CanvasItem, center: Vector2, yields: Dictionary, icon: float, font: Font, max_width: float) -> Rect2:
	var items: Array = []   # [texture, count, number text]
	for y: String in YIELD_ORDER:
		var v: int = int(yields.get(y, 0))
		if v <= 0:
			continue
		items.append([yield_icon(y), v if v <= 3 else 1, "" if v <= 3 else str(v)])
	if items.is_empty():
		return Rect2(center, Vector2.ZERO)
	var fsize: int = maxi(6, int(round(icon * 0.95)))
	var gap: float = maxf(1.0, round(icon / 6.0))
	var widths: Array[float] = []
	for it: Array in items:
		var w: float = icon * float(it[1]) + gap * float(int(it[1]) - 1)
		if not str(it[2]).is_empty():
			w += gap + font.get_string_size(str(it[2]), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
		widths.append(w)
	var rows: Array = [items.duplicate()]
	var row_w: Array[float] = [0.0]
	for w2: float in widths:
		row_w[0] += w2 + gap * 2.0
	if row_w[0] > max_width and items.size() > 1:
		var half: int = (items.size() + 1) / 2
		rows = [items.slice(0, half), items.slice(half)]
		row_w = [0.0, 0.0]
		for i: int in items.size():
			row_w[0 if i < half else 1] += widths[i] + gap * 2.0
	var pad: float = gap
	var plate_w: float = maxf(row_w[0], row_w[rows.size() - 1]) - gap * 2.0 + pad * 2.0
	var plate_h: float = icon * float(rows.size()) + gap * float(rows.size() - 1) + pad * 2.0
	var plate := Rect2((center - Vector2(plate_w, plate_h) / 2.0).round(), Vector2(plate_w, plate_h).round())
	ci.draw_rect(plate, Color(0.05, 0.04, 0.03, 0.62))
	var y0: float = plate.position.y + pad
	var idx := 0
	for r: int in rows.size():
		var x: float = round(center.x - (row_w[r] - gap * 2.0) / 2.0)
		for it2: Array in rows[r]:
			var tex: Texture2D = it2[0]
			for k: int in int(it2[1]):
				if tex != null:
					ci.draw_texture_rect(tex, Rect2(x, y0, icon, icon), false)
				x += icon + gap
			if not str(it2[2]).is_empty():
				var t: String = str(it2[2])
				var tw: float = font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
				ci.draw_string_outline(font, Vector2(x, y0 + icon * 0.82), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, maxi(2, fsize / 4), Color.BLACK)
				ci.draw_string(font, Vector2(x, y0 + icon * 0.82), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color.WHITE)
				x += tw + gap
			x += gap
			idx += 1
		y0 += icon + gap
	return plate


## Icon of a game object: its icon.png, else its main sprite.
static func object_icon(type_name: String, id: String) -> Texture2D:
	var icon: Texture2D = SpriteBank.get_texture(type_name, id, "icon")
	return icon if icon != null else SpriteBank.get_texture(type_name, id, "sprite")


static func icon_rect(tex: Texture2D, size: float) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex
	r.custom_minimum_size = Vector2(size, size)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


## Yield icon with a number, e.g. [wheat] +3.
static func yield_chip(y: String, value: int, signed: bool = false, size: int = 14) -> HBoxContainer:
	var box := hbox(2)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(icon_rect(yield_icon(y), float(size) + 4.0))
	var l := label(("%+d" % value) if signed else str(value), size, Color(yield_color(y)).lightened(0.25))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(l)
	return box


## A row of yield chips for a yields dictionary (zero values skipped).
static func yield_chips(yields: Dictionary, signed: bool = false, size: int = 13) -> HBoxContainer:
	var row := hbox(8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for y: String in ["food", "shields", "trade", "science", "gold", "culture", "faith", "luxury"]:
		if int(yields.get(y, 0)) != 0:
			row.add_child(yield_chip(y, int(yields[y]), signed, size))
	return row


## A labeled progress bar.
static func progress(value: float, max_value: float, color: Color, text: String = "", width: float = 160.0, height: float = 14.0) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = maxf(max_value, 1.0)
	bar.value = clampf(value, 0.0, bar.max_value)
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(width, height)
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	fill.border_color = color.lightened(0.35)
	fill.border_width_top = 1
	bar.add_theme_stylebox_override("fill", fill)
	if not text.is_empty():
		var l := label(text, int(height) - 2, Color.WHITE)
		l.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.add_theme_color_override("font_outline_color", Color.BLACK)
		l.add_theme_constant_override("outline_size", 3)
		l.clip_text = true
		bar.add_child(l)
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	return bar


## A list row: round icon, title, a line of chips or text, and a right-hand note.
## Built as a CardButton so the whole row is clickable.
static func card_row(icon: Texture2D, title_text: String, detail: Control, right_text: String, action: Callable, icon_size: float = 36.0) -> Button:
	var b := Button.new()
	b.theme_type_variation = "CardButton"
	b.pressed.connect(action)
	b.custom_minimum_size = Vector2(0, icon_size + 12.0)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := hbox(8)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 8
	row.offset_right = -8
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(row)
	row.add_child(icon_rect(icon, icon_size))
	var mid := vbox(2)
	mid.alignment = BoxContainer.ALIGNMENT_CENTER
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var t := label(title_text, 15, TEXT)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid.add_child(t)
	if detail != null:
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		mid.add_child(detail)
	row.add_child(mid)
	var r := label(right_text, 13, ACCENT)
	r.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(r)
	return b


static func panel(min_size: Vector2 = Vector2.ZERO) -> PanelContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size = min_size
	return p


static func vbox(sep: int = 6) -> VBoxContainer:
	var b := VBoxContainer.new()
	b.add_theme_constant_override("separation", sep)
	return b


static func hbox(sep: int = 6) -> HBoxContainer:
	var b := HBoxContainer.new()
	b.add_theme_constant_override("separation", sep)
	return b


static func label(text: String, size: int = 14, color: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


## A dialog title on a ribbon.
static func title(text: String) -> Control:
	var center := CenterContainer.new()
	var ribbon := PanelContainer.new()
	ribbon.theme_type_variation = "Ribbon"
	center.add_child(ribbon)
	var l := label(text, 18, Color("#ffe8a0"))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 4)
	ribbon.add_child(l)
	return center


static func primary(text: String, action: Callable, min_width: float = 0.0) -> Button:
	var b := button(text, action, min_width)
	b.theme_type_variation = "PrimaryButton"
	return b


static func button(text: String, action: Callable, min_width: float = 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size.x = min_width
	b.pressed.connect(action)
	return b


static func rich(text: String = "") -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.text = text
	return r


static func clear(node: Node) -> void:
	for c: Node in node.get_children():
		node.remove_child(c)
		c.queue_free()


## A full-screen dimmed overlay with a centered panel; returns the panel's content box.
static func modal(parent: Node, min_size: Vector2, fill: bool = false) -> VBoxContainer:
	var root := Control.new()
	root.name = "Modal"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	var p := panel()
	p.theme_type_variation = "DialogPanel"
	center.add_child(p)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	p.add_child(scroll)
	var box := vbox(8)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	parent.add_child(root)
	var fit := func() -> void: _fit_modal(root, scroll, box, min_size, fill)
	box.minimum_size_changed.connect(fit)
	root.resized.connect(fit)
	fit.call_deferred()
	fit.call()
	return box


## Sizes a modal to its content, never larger than the screen (scrolls instead).
static func _fit_modal(root: Control, scroll: ScrollContainer, box: Control, min_size: Vector2, fill: bool) -> void:
	if not is_instance_valid(root) or not root.is_inside_tree():
		return
	var vp: Vector2 = root.get_viewport_rect().size
	var max_size: Vector2 = vp * Vector2(0.94, 0.9) - Vector2(20, 20)
	var want: Vector2 = box.get_combined_minimum_size().max(min_size)
	var size: Vector2 = max_size if fill else want.min(max_size)
	scroll.custom_minimum_size = size


## A width that fits the screen: the preferred width, at most a share of the window.
static func fit_width(node: Control, preferred: float, share: float = 0.9) -> float:
	return minf(preferred, node.get_viewport_rect().size.x * share)


## Turns a stored message arg into display text: "units:warriors" -> localized name.
static func resolve_arg(world: World, arg: Variant) -> String:
	var s: String = str(arg)
	if not s.contains(":"):
		return s
	var parts: PackedStringArray = s.split(":", true, 1)
	var data: GameData = world.data
	var lang: String = Data.language
	match parts[0]:
		"str":
			return Data.t(parts[1])
		"religion":
			return world.religion_name(parts[1], lang)
		"leader":
			return GameData.text_of(data.find("civilizations", parts[1]), "leader", lang)
		"taxes":
			return Data.t("tax_level_" + parts[1])
		"policies":
			return Policies.card_name(world, parts[1], lang)
		"units", "buildings", "districts", "techs", "civics", "governments", "civilizations", "beliefs", "improvements", "eras", "terrain", "resources", "natural_wonders", "soils", "great_people":
			return GameData.text_of(data.find(parts[0], parts[1]), "name", lang)
	return s


static func format_message(world: World, msg: Dictionary) -> String:
	var args: Array = []
	for a: Variant in msg.get("args", []):
		if typeof(a) == TYPE_INT or typeof(a) == TYPE_FLOAT:
			args.append(int(a))
		else:
			args.append(resolve_arg(world, a))
	var template: String = Data.t(str(msg["key"]))
	var count: int = template.count("%s") + template.count("%d")
	if count != args.size():
		return template
	return template % args


static func year_text(year: int) -> String:
	return Data.t("hud_year_bc", [-year]) if year < 0 else Data.t("hud_year_ad", [year])


## Colored square plus the localized yield name, for rich text.
static func yield_tag(y: String, value: int) -> String:
	return "[color=%s]■[/color] %s %d" % [yield_color(y), Data.t("yield_" + y), value]


static func yield_color(y: String) -> String:
	return {"food": "#7cd04a", "shields": "#e0904a", "trade": "#f0d040", "science": "#6ab0ff", "gold": "#ffd040", "culture": "#d080ff", "faith": "#e8e8ff", "luxury": "#ff90c0"}.get(y, "#ffffff")


## Localized description of one effect from YAML.
static func effect_text(e: Dictionary) -> String:
	var kind: String = str(e.get("kind", ""))
	var v: int = int(e.get("value", 0))
	var y: String = Data.t("yield_" + str(e.get("yield", ""))) if e.has("yield") else ""
	var out: String
	match kind:
		"yield_flat", "yield_pct", "yield_per_follower":
			out = Data.t("eff_" + kind, [v, y])
		"tile_yield":
			out = Data.t("eff_tile_yield_min", [v, y, int(e["min"])]) if e.has("min") else Data.t("eff_tile_yield", [v, y])
			if e.has("terrain"):
				var names: PackedStringArray = []
				for t: String in e["terrain"]:
					names.append(Data.name_of("terrain", t))
				out += " (%s)" % ", ".join(names)
		"tile_penalty":
			out = Data.t("eff_tile_penalty", [v, int(e.get("threshold", 2))])
		"unit_strength_pct":
			out = Data.t("eff_unit_strength_pct", [v, Data.t("word_" + str(e.get("stat", "attack")))])
		"production_pct":
			out = Data.t("eff_production_pct", [v, Data.t("word_" + str(e.get("target", "any")))])
		"specialist_yield":
			out = Data.t("eff_specialist_yield", [v, y, Data.name_of("specialists", str(e.get("specialist", "")))])
		"unit_moves":
			out = Data.t("eff_unit_moves", [v, Data.t("word_" + str(e.get("domain", "land")))])
		"veteran_units":
			out = Data.t("eff_veteran_units")
		"policy_slot":
			out = Data.t("eff_policy_slot", [v, Data.t("pol_slot_" + str(e.get("slot", "wildcard")))])
		_:
			out = Data.t("eff_" + kind, [v])
	if str(e.get("scope", "")) == "player":
		out += " " + Data.t("eff_player_wide")
	if bool(e.get("capital_only", false)):
		out += " " + Data.t("eff_capital_only")
	return out


## The object's description.md text in the current language ("" when there is none).
static func description(item: Dictionary) -> String:
	return GameData.text_of(item, "description", Data.language)


## Sound id of an object event (sounds/<event>.yaml in its folder), or the fallback.
static func object_sound(item: Dictionary, event: String, fallback: String) -> String:
	var sounds: Dictionary = item.get("sounds", {})
	return str(sounds.get(event, fallback))


## Where a wonder may stand, in words: "hills or mountains; temperate or subtropical zone; on a river".
static func tile_rule_text(spec: Dictionary) -> String:
	var parts: PackedStringArray = []
	var ter: PackedStringArray = []
	for t: String in spec.get("terrain", []):
		ter.append(Data.name_of("terrain", t).to_lower())
	if not ter.is_empty():
		parts.append(Data.t("rule_terrain", [", ".join(ter)]))
	var zs: PackedStringArray = []
	for z: String in spec.get("zones", []):
		zs.append(Data.t("zone_" + z).to_lower())
	if not zs.is_empty():
		parts.append(Data.t("rule_zones", [", ".join(zs)]))
	for flag: String in ["river", "fresh_water", "coastal", "border"]:
		if bool(spec.get(flag, false)):
			parts.append(Data.t("rule_" + flag))
	if spec.has("near_district"):
		parts.append(Data.t("rule_near_district", [Data.name_of("districts", str(spec["near_district"]))]))
	return "; ".join(parts)
