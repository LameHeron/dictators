class_name CityView
extends Control
## Top-down preview of a city: every tile within the work radius drawn large,
## the city center, districts with their names and buildings, worked tiles with
## citizens and yields, and highlighted sites while placing a district.

signal tile_clicked(cell: Vector2i)

var game: GameScreen
var city_id: int = -1
var report: Dictionary = {}
var sites: Array[Vector2i] = []
var site_yields: Dictionary = {}   # Vector2i -> yields the placed district would give
var scale_factor: float = 3.0
var _origin := Vector2.ZERO
var _font: Font
var _icon: float = 12.0   # yield icon size in local pixels


func _ready() -> void:
	_font = ThemeDB.fallback_font
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	custom_minimum_size = Vector2(320, 240)


func _radius() -> int:
	var c: City = game.world.city(city_id)
	return mini(maxi(c.border_radius, 2), game.world.data.rule_int("city.work_radius", 3))


## Local pixel position of a cell relative to the city center (unwrapped offsets).
func _cell_pos(rel_axial: Vector2i) -> Vector2:
	var s: float = scale_factor
	var x: float = MapRenderer.W * s * (float(rel_axial.x) + float(rel_axial.y) / 2.0)
	var y: float = MapRenderer.STEP * s * float(rel_axial.y)
	return _origin + Vector2(x, y)


func _cells() -> Array:
	# [world cell, local position]
	var out: Array = []
	var c: City = game.world.city(city_id)
	var r: int = _radius()
	var center_ax: Vector2i = Hex.offset_to_axial(c.cell)
	for unwrapped: Vector2i in Hex.spiral(c.cell, r):
		if not game.world.map.in_bounds(unwrapped):
			continue
		var rel: Vector2i = Hex.offset_to_axial(unwrapped) - center_ax
		out.append([game.world.map.wrap_cell(unwrapped), _cell_pos(rel), unwrapped])
	return out


func _draw() -> void:
	var c: City = game.world.city(city_id)
	if c == null:
		return
	var world: World = game.world
	var r: int = _radius()
	var fit: float = minf(size.x / (MapRenderer.W * float(2 * r + 2)), size.y / (MapRenderer.STEP * float(2 * r + 2)))
	# Snap to whole physical pixels per art pixel so the pixel art stays crisp.
	var ui: float = maxf(UiScale.scale, 0.01)
	scale_factor = maxf(1.0, floorf(fit * ui)) / ui
	# Yield icons (12 art px) at a whole number of screen pixels per art pixel.
	var k: float = scale_factor * ui
	_icon = 12.0 * maxf(1.0, floorf(k / 2.0)) / ui
	_origin = size / 2.0
	draw_rect(Rect2(Vector2.ZERO, size), UiKit.BG_DARK)
	var s: float = scale_factor
	var tex_size := Vector2(MapRenderer.W, MapRenderer.H) * s
	var tiles: Dictionary = report.get("tiles", {})
	var workable: Array[Vector2i] = Economy.workable_tiles(world, c)
	var cells: Array = _cells()
	# Ground first, then everything built or flowing on it, drawn by the map
	# renderer itself (soft edges, rivers, bridges, roads, farms, mines) at
	# this view's scale.
	for e0: Array in cells:
		var cell0: Vector2i = e0[0]
		var pos0: Vector2 = e0[1]
		if not world.is_explored(c.owner, cell0):
			draw_colored_polygon(_hex(pos0, s), Color(0.02, 0.02, 0.04))
			continue
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(s, s))
	for eg: Array in cells:
		if world.is_explored(c.owner, eg[0]):
			game.renderer.draw_ground(self, eg[0], (eg[1] as Vector2) / s)
	for e1: Array in cells:
		if world.is_explored(c.owner, e1[0]):
			game.renderer.draw_tile_features(self, e1[2], e1[0], (e1[1] as Vector2) / s)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	for e: Array in cells:
		var cell: Vector2i = e[0]
		var pos: Vector2 = e[1]
		if not world.is_explored(c.owner, cell):
			continue
		var rid: String = Deposits.visible_resource(world, c.owner, cell)
		var rtex: Texture2D = SpriteBank.get_texture("resources", rid)
		if rtex != null:
			var tint: Color = Color.WHITE if Deposits.missing_techs(world, c.owner, cell).is_empty() else Color(0.45, 0.45, 0.5, 0.9)
			draw_texture_rect(rtex, Rect2(pos + Vector2(7, -5) * s - rtex.get_size() * s / 2.0, rtex.get_size() * s), false, tint)
		elif not rid.is_empty():
			var rc := Color.html(str(world.data.find("resources", rid).get("color", "#ffffff")))
			draw_rect(Rect2(pos + Vector2(7, -5) * s - Vector2(3, 3) * s, Vector2(6, 6) * s), Color.BLACK)
			draw_rect(Rect2(pos + Vector2(7, -5) * s - Vector2(2, 2) * s, Vector2(4, 4) * s), rc)
		var did: String = world.district_id_at(cell)
		var owner_city: int = world.tile_city_id(cell)
		if cell == c.cell:
			_draw_center(pos, s, c)
		elif not did.is_empty() and did != "city_center":
			if did == "wonder":
				_draw_wonder(pos, s, str(world.district_city(cell).wonder_tiles.get(cell, "")) if world.district_city(cell) != null else "")
			else:
				_draw_district(pos, s, did, world.district_city(cell))
		elif owner_city != c.id or not workable.has(cell):
			draw_colored_polygon(_hex(pos, s), Color(0, 0, 0, 0.5))
		if c.worked.has(cell):
			var outline: PackedVector2Array = _hex(pos, s * 0.9)
			outline.append(outline[0])
			draw_polyline(outline, Color(1, 1, 1, 0.9), 2.0)
			_draw_citizen(pos + Vector2(-2, -7) * s)
		if tiles.has(cell) and (c.worked.has(cell) or cell == c.cell or not did.is_empty()):
			UiKit.draw_yield_row(self, pos + Vector2(0, 9) * s, tiles[cell], _icon, _font, 26.0 * s)
		if sites.has(cell):
			var hp: PackedVector2Array = _hex(pos, s * 0.85)
			draw_colored_polygon(hp, Color(0.55, 1.0, 0.35, 0.35))
			hp.append(hp[0])
			draw_polyline(hp, Color(0.65, 1.0, 0.45), 2.0)
			if site_yields.has(cell):
				UiKit.draw_yield_row(self, pos + Vector2(0, 9) * s, site_yields[cell], _icon, _font, 26.0 * s)


func _hex(pos: Vector2, s: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for k: Vector2 in MapRenderer.CORNERS:
		pts.append(pos + k * s)
	return pts


func _draw_center(pos: Vector2, s: float, c: City) -> void:
	var col: Color = game.world.player(c.owner).color
	var dtex: Texture2D = SpriteBank.get_texture("districts", "city_center")
	var ctex: Texture2D = SpriteBank.get_texture("districts", "city_center", "city_%d" % SpriteBank.city_tier(c.size))
	if dtex != null and ctex != null:
		var tex_size := Vector2(MapRenderer.W, MapRenderer.H) * s
		draw_texture_rect(dtex, Rect2(pos - tex_size / 2.0, tex_size), false)
		var r2 := Rect2(pos - Vector2(7, 7) * s, Vector2(14, 14) * s)
		draw_rect(r2.grow(2.0), Color.BLACK)
		draw_rect(r2, Color(col, 0.85))
		draw_texture_rect(ctex, r2, false)
		_label(pos + Vector2(0, -10) * s, c.name, Color.WHITE, 12, true)
		return
	var r := Rect2(pos - Vector2(8, 8) * s, Vector2(16, 16) * s)
	draw_rect(r.grow(2.0), Color.BLACK)
	draw_rect(r, col)
	# Little houses for population.
	for i: int in mini(c.size, 9):
		var hx: float = float(i % 3) * 5.0 - 5.0
		var hy: float = float(i / 3) * 5.0 - 6.0
		draw_rect(Rect2(pos + Vector2(hx - 1.5, hy) * s, Vector2(3, 3) * s), col.darkened(0.5))
	_label(pos + Vector2(0, -10) * s, c.name, Color.WHITE)


func _draw_wonder(pos: Vector2, s: float, wid: String) -> void:
	var tex: Texture2D = SpriteBank.get_texture("buildings", wid, "sprite")
	if tex == null:
		tex = SpriteBank.get_texture("buildings", wid, "icon")
	if tex != null:
		var ts := Vector2(MapRenderer.W, MapRenderer.H) * s
		draw_texture_rect(tex, Rect2(pos - ts / 2.0, ts), false)
	_label(pos + Vector2(0, -12) * s, Data.name_of("buildings", wid), Color("#ffe07a"), 12, true)


func _draw_district(pos: Vector2, s: float, did: String, owner: City) -> void:
	var dd: Dictionary = game.world.data.find("districts", did)
	var dtex: Texture2D = SpriteBank.get_texture("districts", did)
	var plate: bool = dtex != null
	if dtex != null:
		var tex_size := Vector2(MapRenderer.W, MapRenderer.H) * s
		draw_texture_rect(dtex, Rect2(pos - tex_size / 2.0, tex_size), false)
	else:
		var col := Color.html(str(dd.get("color", "#cccccc")))
		var hp: PackedVector2Array = _hex(pos, s * 0.82)
		draw_colored_polygon(hp, Color(col, 0.8))
		hp.append(hp[0])
		draw_polyline(hp, Color.BLACK, 2.0)
	_label(pos + Vector2(0, -5) * s, Data.text(dd), Color.WHITE if plate else Color.BLACK, 12, plate)
	if owner != null:
		_draw_specialists(pos + Vector2(0, -12) * s, s, did, owner)
		var names: PackedStringArray = []
		for b: String in owner.buildings:
			if game.world.data.find("buildings", b).get("district", "") == did:
				names.append(Data.name_of("buildings", b))
		if not names.is_empty():
			_label(pos + Vector2(0, 1) * s, ", ".join(names), Color(0.95, 0.9, 0.7) if plate else Color(0.1, 0.1, 0.1), 10, plate)


func _label(pos: Vector2, text: String, col: Color, fsize: int = 12, plate: bool = false) -> void:
	var w: float = _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
	if plate:
		draw_rect(Rect2(pos - Vector2(w / 2.0 + 3.0, float(fsize)), Vector2(w + 6.0, float(fsize) + 4.0)), Color(0, 0, 0, 0.72))
	draw_string(_font, pos - Vector2(w / 2.0, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)


## A citizen figure marks a worked tile.
func _draw_citizen(at: Vector2) -> void:
	var tex: Texture2D = load("res://assets/ui/citizens/content.png") as Texture2D
	var sz := Vector2(_icon * 0.8, _icon)
	var r := Rect2((at - sz / 2.0).round(), sz.round())
	draw_rect(r.grow(1.0), Color(0.05, 0.04, 0.03, 0.62))
	if tex != null:
		draw_texture_rect(tex, r, false)


## Icons of the specialists working in a district.
func _draw_specialists(pos: Vector2, s: float, did: String, owner: City) -> void:
	var slots: Dictionary = game.world.data.find("districts", did).get("specialists", {})
	var icons: Array[Texture2D] = []
	for sid: String in slots:
		for i: int in mini(int(owner.specialists.get(sid, 0)), int(slots[sid])):
			icons.append(UiKit.object_icon("specialists", sid))
	if icons.is_empty():
		return
	var w: float = _icon * float(icons.size()) + float(icons.size() - 1)
	var x: float = round(pos.x - w / 2.0)
	draw_rect(Rect2(x - 1, pos.y - 1, w + 2, _icon + 2), Color(0.05, 0.04, 0.03, 0.62))
	for t: Texture2D in icons:
		if t != null:
			draw_texture_rect(t, Rect2(x, pos.y, _icon, _icon), false)
		x += _icon + 1.0


func _gui_input(event: InputEvent) -> void:
	var b := event as InputEventMouseButton
	if b == null or not b.pressed or b.button_index != MOUSE_BUTTON_LEFT:
		return
	var best := Vector2i(-1, -1)
	var best_d := INF
	for e: Array in _cells():
		var d: float = (e[1] as Vector2).distance_to(b.position)
		if d < best_d:
			best_d = d
			best = e[0]
	if best_d < MapRenderer.W * scale_factor * 0.55:
		tile_clicked.emit(best)
		accept_event()
