class_name MapRenderer
extends Node2D
## Draws a hex map: terrain, rivers, improvements, resources, districts, borders,
## fog of war, cities and units. Only cells inside the camera view are drawn, so
## large maps stay fast, and maps that wrap on x scroll endlessly.
## Used by the game (with a World) and by the map editor (map + data only).

signal cell_hovered(cell: Vector2i)
signal cell_pressed(cell: Vector2i, button: int)

const W: float = float(TileArt.TILE_W)
const H: float = float(TileArt.TILE_H)
const STEP: float = float(TileArt.ROW_STEP)
## Hex corners relative to the center, matching Hex.DIRECTIONS edges (E, SE, SW, W, NW, NE).
const CORNERS: Array[Vector2] = [
	Vector2(W / 2.0, -H / 4.0), Vector2(W / 2.0, H / 4.0), Vector2(0.0, H / 2.0),
	Vector2(-W / 2.0, H / 4.0), Vector2(-W / 2.0, -H / 4.0), Vector2(0.0, -H / 2.0),
]
const FOG_SEEN: Color = Color(0, 0, 0, 0.45)
const UNKNOWN: Color = Color(0.02, 0.02, 0.04)

var data: GameData
var map: HexMap
var world: World = null
var viewer: int = -1                 # player whose fog is shown; -1 shows everything
var art := TileArt.new()
var show_grid: bool = false        # hex outlines (Ctrl+G in the game)
var show_units: bool = true
var show_resources: bool = true
var show_yields: bool = false
var overlay: String = ""            # map display mode, see MapOverlay
var interactive: bool = true         # emit cell_pressed on clicks (the editor handles input itself)
var highlights: Dictionary = {}      # Vector2i -> Color
var reach: Dictionary = {}           # Vector2i -> turn (1 or 2) for the selected unit
var targets: Dictionary = {}         # Vector2i -> true: enemies the selected unit can attack
var sites: Dictionary = {}           # Vector2i -> true: where the selected settler may found a city
var path_label: String = ""          # shown at the end of the path (turns to get there)
var path: Array[Vector2i] = []
var selected_unit: int = -1
var selected_cell := Vector2i(-1, -1)
var hovered := Vector2i(-1, -1)
var font: Font
var lang: String = "en"

var _blink: bool = true
var _blink_time: float = 0.0
var _last_view := Rect2()
var _worked_cache: Dictionary = {}

## City banners fade while the mouse is over them and while units stand under
## them, so the map below stays readable.
const BANNER_HOVER_ALPHA: float = 0.1
const BANNER_UNITS_ALPHA: float = 0.5
var _banner_rects: Array = []     # [Rect2, city id] of the banners drawn last
var _hovered_banner: int = -1     # city id of the banner under the mouse
var _mouse_inside: bool = true
var _label_alpha: float = 1.0     # alpha factor while drawing a banner


func _ready() -> void:
	font = ThemeDB.fallback_font
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


func setup(data_: GameData, map_: HexMap, world_: World = null, viewer_: int = -1) -> void:
	data = data_
	map = map_
	world = world_
	viewer = viewer_
	art.build(data)
	_blend_cache.clear()
	_clear_chunks()
	# Anything that happens in the world may change fog, borders or districts.
	if world != null:
		if not world.changed.is_connected(_on_world_changed):
			world.changed.connect(_on_world_changed)
		if not world.event.is_connected(_on_world_event):
			world.event.connect(_on_world_event)
	queue_redraw()


func _on_world_changed() -> void:
	_world_rev += 1
	queue_redraw()


func _on_world_event(_kind: String, _info: Dictionary) -> void:
	_world_rev += 1
	queue_redraw()


## Call when per-turn state the renderer cannot see changed (visibility).
func refresh_state() -> void:
	_world_rev += 1
	queue_redraw()


func world_width() -> float:
	return float(map.width) * W if map != null else 0.0


func world_size() -> Vector2:
	if map == null:
		return Vector2.ZERO
	return Vector2(float(map.width) * W + W / 2.0, float(map.height) * STEP + H / 4.0)


## Center of a cell in local pixels (unwrapped: x may lie outside the map for wrapped copies).
func cell_center(cell: Vector2i) -> Vector2:
	var odd: float = W / 2.0 if (cell.y & 1) == 1 else 0.0
	return Vector2(float(cell.x) * W + odd + W / 2.0, float(cell.y) * STEP + H / 2.0)


## Unwrapped cell under a local point.
func cell_at_unwrapped(p: Vector2) -> Vector2i:
	var scale_x: float = (Hex.SQRT3 * 16.0) / W
	var hp := Vector2((p.x - W / 2.0) * scale_x, (p.y - H / 2.0) * (24.0 / STEP))
	return Hex.from_pixel(hp, 16.0)


## Cell under a local point, wrapped onto the map.
func cell_at(p: Vector2) -> Vector2i:
	return map.wrap_cell(cell_at_unwrapped(p))


func hex_points(center: Vector2, inset: float = 0.0) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var k: float = 1.0 - inset
	for c: Vector2 in CORNERS:
		pts.append(center + c * k)
	return pts


func _process(delta: float) -> void:
	if map == null:
		return
	var view: Rect2 = _view_rect()
	if view != _last_view:
		_last_view = view
		queue_redraw()
	if not map.changed_cells.is_empty() or map.changed_all:
		_redraw_changed()
	if selected_unit >= 0:
		_blink_time += delta
		if _blink_time > 0.35:
			_blink_time = 0.0
			_blink = not _blink
			queue_redraw()


# ---------------------------------------------------------------- chunks

## Cells per side of a cached map chunk.
const CHUNK: int = 16
## Extra pixels around a chunk texture for things spilling over its edge.
const MARGIN: int = 24
## Chunk layers: ground, what stands on it, per-turn state (borders, tints,
## resources, districts), and the fog of war (drawn through fog.gdshader).
const LAYERS: int = 4
const FOG_UNKNOWN: Color = Color(1, 0, 0, 1)   # mask colors of the fog layer
const FOG_FOGGED: Color = Color(0, 0, 0, 1)
var _fog_material: ShaderMaterial

var _baked: Dictionary = {}    # Vector3i(kx, ky, layer) -> [SubViewport, MapChunk]
var _sprites: Dictionary = {}  # Vector4i(kx, ky, layer, copy) -> Sprite2D
var _layers: Array[Node2D] = []
var _state_sig: String = ""
var _world_rev: int = 0


func _clear_chunks() -> void:
	for pair: Array in _baked.values():
		(pair[0] as SubViewport).queue_free()
	for spr: Sprite2D in _sprites.values():
		spr.queue_free()
	_baked.clear()
	_sprites.clear()
	_state_sig = ""
	if _layers.is_empty():
		# Behind the renderer, bottom to top; each holds the chunk sprites of
		# one layer, so things spilling over a chunk edge are never covered by
		# the next chunk's ground.
		for li: int in LAYERS:
			var layer := Node2D.new()
			layer.show_behind_parent = true
			layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			add_child(layer)
			_layers.append(layer)


func _chunk_counts() -> Vector2i:
	return Vector2i(ceili(float(map.width) / float(CHUNK)), ceili(float(map.height) / float(CHUNK)))


## The baked texture of a chunk layer, created (and drawn once) on first use.
func _bake(kx: int, ky: int, li: int) -> Array:
	var key := Vector3i(kx, ky, li)
	if _baked.has(key):
		return _baked[key]
	var vp := SubViewport.new()
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.size = Vector2i(int(W * CHUNK + W / 2.0) + MARGIN * 2, int(STEP * CHUNK + H / 4.0) + MARGIN * 2)
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	vp.canvas_item_default_texture_repeat = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_REPEAT_ENABLED
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var node := MapChunk.new()
	node.renderer = self
	node.key = Vector2i(kx, ky)
	node.layer = li
	node.position = Vector2(MARGIN, MARGIN) - _chunk_origin(kx, ky)
	vp.add_child(node)
	add_child(vp)
	var pair: Array = [vp, node]
	_baked[key] = pair
	return pair


func _chunk_origin(kx: int, ky: int) -> Vector2:
	return Vector2(float(kx * CHUNK) * W, float(ky * CHUNK) * STEP)


func _rebake(pair: Array) -> void:
	(pair[1] as MapChunk).queue_redraw()
	(pair[0] as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE


## Shows the chunk textures covering the view (one copy per wrap of the map),
## hides the rest, and re-bakes chunks whose cells or state changed.
func _update_chunks(view: Rect2) -> void:
	var counts: Vector2i = _chunk_counts()
	var cw: float = W * CHUNK
	var chh: float = STEP * CHUNK
	var ww: float = world_width()
	var c0: int = floori((view.position.x - cw) / ww) if map.wrap_x else 0
	var c1: int = floori(view.end.x / ww) if map.wrap_x else 0
	var wanted: Dictionary = {}
	for copy: int in range(c0, c1 + 1):
		for ky: int in counts.y:
			var oy: float = float(ky) * chh
			if oy + chh + MARGIN < view.position.y or oy - MARGIN > view.end.y:
				continue
			for kx: int in counts.x:
				var ox: float = float(kx) * cw + ww * float(copy)
				if ox + cw + W + MARGIN < view.position.x or ox - MARGIN > view.end.x:
					continue
				for li: int in LAYERS:
					var key := Vector4i(kx, ky, li, copy)
					wanted[key] = true
					if not _sprites.has(key):
						var spr := Sprite2D.new()
						spr.centered = false
						spr.texture = (_bake(kx, ky, li)[0] as SubViewport).get_texture()
						spr.position = Vector2(ox, oy) - Vector2(MARGIN, MARGIN)
						if li == 3:
							spr.material = _fog_mat()
						_layers[li].add_child(spr)
						_sprites[key] = spr
	for k2: Vector4i in _sprites.keys():
		if not wanted.has(k2):
			(_sprites[k2] as Sprite2D).queue_free()
			_sprites.erase(k2)
	_redraw_changed()


func _redraw_changed() -> void:
	# Per-turn state: re-bake every state chunk when anything it shows changed.
	var sig: String = "%s|%s|%s|%s|%s|%d|%d" % [overlay, MapOverlay.climate_view, show_grid, show_yields, show_resources, viewer, _world_rev]
	if sig != _state_sig:
		_state_sig = sig
		for key: Vector3i in _baked:
			if key.z >= 2:
				_rebake(_baked[key])
	if map.changed_all:
		map.changed_all = false
		map.changed_cells.clear()
		for pair: Array in _baked.values():
			_rebake(pair)
		return
	if map.changed_cells.is_empty():
		return
	for key2: Vector3i in _baked:
		var x0: int = key2.x * CHUNK - 1
		var y0: int = key2.y * CHUNK - 1
		for cell: Vector2i in map.changed_cells:
			var dx: int = posmod(cell.x - x0, map.width) if map.wrap_x else cell.x - x0
			var dy: int = cell.y - y0
			if dx >= 0 and dx < CHUNK + 2 and dy >= 0 and dy < CHUNK + 2:
				_rebake(_baked[key2])
				break
	map.changed_cells.clear()


var prof_chunk_us: int = 0
var prof_main_us: int = 0
var prof_chunks: int = 0


## Draws one chunk layer into its texture. Called from MapChunk._draw.
func draw_chunk(ch: MapChunk, key: Vector2i) -> void:
	var t0: int = Time.get_ticks_usec()
	_ci = ch
	var cells: Array = _chunk_cells(key)
	match ch.layer:
		0:
			for e: Array in cells:
				_draw_ground(ch, e[1], e[2])
			for e2: Array in cells:
				_draw_fringes(e2[0], e2[1], e2[2])
			for ec: Array in cells:
				_draw_coast_fill(ch, ec[0], ec[1], ec[2])
			for el: Array in cells:
				_draw_coast_line(ch, el[0], el[1], el[2])
			for e3: Array in cells:
				if map.has_river(e3[1]):
					_draw_river(e3[0], e3[1], e3[2])
		1:
			_draw_overlay_chunk(ch, cells)
		2:
			_draw_state_chunk(cells)
		3:
			_draw_fog_chunk(cells)
	_ci = self
	prof_chunk_us += Time.get_ticks_usec() - t0
	prof_chunks += 1


## Per-turn state of a chunk: unknown and fogged cells with soft edges,
## display mode tints, resources, districts, grid, yields and borders.
func _draw_state_chunk(cells: Array) -> void:
	if not overlay.is_empty() and world != null:
		for eo: Array in cells:
			if _vis(eo[1]) != Player.VIS_UNKNOWN:
				var tint: Color = MapOverlay.cell_tint(world, viewer, eo[1], overlay)
				if tint.a > 0.0:
					_ci.draw_colored_polygon(hex_points(eo[2]), tint)
		if overlay == "climate" and MapOverlay.climate_view == "temperature":
			for ez: Array in cells:
				if _vis(ez[1]) != Player.VIS_UNKNOWN:
					_draw_zone_edges(ez[0], ez[1], ez[2])
	if world != null and (not world.ash.is_empty() or not world.rumble.is_empty() or not world.fallout.is_empty()):
		for ea: Array in cells:
			if _vis(ea[1]) == Player.VIS_UNKNOWN:
				continue
			if world.ash.has(ea[1]):
				_draw_ash(ea[2], int(world.ash[ea[1]]))
			if world.rumble.has(ea[1]):
				_draw_smoke(ea[2])
	if world != null and not world.fallout.is_empty():
		for ef: Array in cells:
			if world.fallout.has(ef[1]) and _vis(ef[1]) != Player.VIS_UNKNOWN:
				_ci.draw_colored_polygon(hex_points(ef[2], 0.05), Color(0.6, 0.8, 0.1, 0.35))
				for k: int in 3:
					_ci.draw_circle(ef[2] + Vector2(-8 + k * 8, (k % 2) * 6 - 3), 2.0, Color(0.85, 0.9, 0.2, 0.9))
	for e3: Array in cells:
		if _vis(e3[1]) != Player.VIS_UNKNOWN and (show_resources or overlay == "resources"):
			_draw_resource(e3[1], e3[2])
	if world != null:
		for e4: Array in cells:
			var did: String = world.district_id_at(e4[1])
			if _vis(e4[1]) != Player.VIS_UNKNOWN and not did.is_empty() and did != "city_center":
				_draw_district(e4[2], did, world.district_city(e4[1]), e4[1])
	if show_grid:
		for e5: Array in cells:
			var pts: PackedVector2Array = hex_points(e5[2])
			pts.append(pts[0])
			_ci.draw_polyline(pts, Color(0, 0, 0, 0.25), 1.0)
	if show_yields:
		for e6: Array in cells:
			if _vis(e6[1]) != Player.VIS_UNKNOWN:
				_draw_yields(e6[1], e6[2])
	if world != null:
		for e7: Array in cells:
			_draw_borders(e7[0], e7[1], e7[2])



## The fog of war mask of a chunk (see fog.gdshader): fogged cells, then
## unexplored ones, each with ragged soft edges into their neighbors.
func _draw_fog_chunk(cells: Array) -> void:
	if world == null or viewer < 0:
		return
	for e8: Array in cells:
		var v: int = _vis(e8[1])
		if v == Player.VIS_EXPLORED:
			_ci.draw_colored_polygon(hex_points(e8[2]), FOG_FOGGED)
		elif v == Player.VIS_VISIBLE:
			_fog_edges(e8[0], e8[1], e8[2], Player.VIS_EXPLORED, FOG_FOGGED)
	for e9: Array in cells:
		if _vis(e9[1]) == Player.VIS_UNKNOWN:
			_ci.draw_colored_polygon(hex_points(e9[2]), FOG_UNKNOWN)
		else:
			_fog_edges(e9[0], e9[1], e9[2], Player.VIS_UNKNOWN, FOG_UNKNOWN)


func _fog_mat() -> ShaderMaterial:
	if _fog_material == null:
		_fog_material = ShaderMaterial.new()
		_fog_material.shader = load("res://addons/gdcore/ui/fog.gdshader") as Shader
		_fog_material.set_shader_parameter("paper", load("res://assets/ui/fog_paper.png") as Texture2D)
	return _fog_material


func _draw_resource(c3: Vector2i, center: Vector2) -> void:
	var rid: String = map.resource_at(c3) if world == null else Deposits.visible_resource(world, viewer, c3)
	if rid.is_empty():
		return
	var center3: Vector2 = center + Vector2(W * 0.22, H * 0.18)
	var rtex: Texture2D = SpriteBank.get_texture("resources", rid)
	# Grey when the owner cannot extract it yet.
	var usable: bool = world == null or viewer < 0 or Deposits.missing_techs(world, viewer, c3).is_empty()
	if rtex != null:
		_ci.draw_texture(rtex, (center3 - rtex.get_size() / 2.0).round(), Color.WHITE if usable else Color(0.45, 0.45, 0.5, 0.9))
	else:
		var res: Dictionary = data.find("resources", rid)
		_ci.draw_rect(Rect2(center3 - Vector2(4, 4), Vector2(8, 8)), Color.BLACK)
		_ci.draw_rect(Rect2(center3 - Vector2(3, 3), Vector2(6, 6)), Color.html(str(res.get("color", "#ffffff"))))


## A cell's ground: flat terrain as a hex of its seamless texture sampled at
## the cell's world position (so the pattern continues across cells), other
## terrain as its tile sprite.
func draw_ground(ci: CanvasItem, c: Vector2i, center: Vector2) -> void:
	_draw_ground(ci, c, center)


func _draw_ground(ci: CanvasItem, c: Vector2i, center: Vector2) -> void:
	var tid: String = map.terrain_at(c)
	var g: Texture2D = art.ground(tid)
	if g == null:
		var tex: Texture2D = art.texture(tid, c)
		if tex != null:
			ci.draw_texture(tex, center - Vector2(W, H) / 2.0)
		return
	var pts: PackedVector2Array = hex_points(center)
	var uvs := PackedVector2Array()
	var origin: Vector2 = cell_center(c) - center   # sample by the wrapped cell: copies match
	var gs: Vector2 = g.get_size()
	for pt: Vector2 in pts:
		uvs.append((pt + origin) / gs)
	ci.draw_colored_polygon(pts, Color.WHITE, uvs, g)


# ---------------------------------------------------------------- coast

## Share of a hex edge rounded off at each coastal corner.
const COAST_CUT: float = 0.42
const SAND: Color = Color("#e6d08c")
const SAND_DARK: Color = Color("#b89a58")
const FOAM: Color = Color(0.85, 0.95, 1.0, 0.75)


func _is_water(c: Vector2i) -> bool:
	return map.in_bounds(c) and not map.is_land_index(map.index_of(c))


func _corner_curve(a: Vector2, corner: Vector2, b: Vector2) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i: int in 9:
		var t: float = float(i) / 8.0
		pts.append(a * (1.0 - t) * (1.0 - t) + corner * 2.0 * (1.0 - t) * t + b * t * t)
	return pts


## The textured fill polygon cut between a coastal corner and its curve.
func _corner_fill(ci: CanvasItem, pts: PackedVector2Array, corner: Vector2, tex: Texture2D, world_shift: Vector2, fallback: Color) -> void:
	var poly := PackedVector2Array(pts)
	poly.append(corner)
	if tex == null:
		ci.draw_colored_polygon(poly, fallback)
		return
	var uvs := PackedVector2Array()
	var gs: Vector2 = tex.get_size()
	for pt: Vector2 in poly:
		uvs.append((pt + world_shift) / gs)
	ci.draw_colored_polygon(poly, Color.WHITE, uvs, tex)


## Rounds the coast at hex corners: a land corner between two water cells is
## cut away by a curve (water fills it); a water corner between two land cells
## is filled with land up to a curve. Straight coast stays in the middle of edges.
func _draw_coast_fill(ci: CanvasItem, u: Vector2i, c: Vector2i, center: Vector2) -> void:
	var water: bool = _is_water(c)
	var shift: Vector2 = cell_center(c) - center
	for k: int in 6:
		var n_prev: Vector2i = map.wrap_cell(Hex.neighbor(u, (k + 5) % 6))
		var n_next: Vector2i = map.wrap_cell(Hex.neighbor(u, k))
		if not map.in_bounds(n_prev) or not map.in_bounds(n_next):
			continue
		var wp: bool = _is_water(n_prev)
		var wn: bool = _is_water(n_next)
		if water == wp or water == wn or wp != wn:
			continue
		# Corner k with both neighbors of the other kind.
		var pk: Vector2 = center + CORNERS[k]
		var a: Vector2 = pk + (center + CORNERS[(k + 5) % 6] - pk) * COAST_CUT
		var b: Vector2 = pk + (center + CORNERS[(k + 1) % 6] - pk) * COAST_CUT
		var other: String = map.terrain_at(n_next)
		var tex: Texture2D = art.ground_any(other)
		var col := Color.html(str(data.find("terrain", other).get("color", "#3060c0")))
		_corner_fill(ci, _corner_curve(a, pk, b), pk, tex, shift, col)


## Beach and surf along the coast: drawn by land cells for straight edge middles
## and convex corners, by water cells for concave corners.
func _draw_coast_line(ci: CanvasItem, u: Vector2i, c: Vector2i, center: Vector2) -> void:
	var water: bool = _is_water(c)
	for k: int in 6:
		var n_prev: Vector2i = map.wrap_cell(Hex.neighbor(u, (k + 5) % 6))
		var n_next: Vector2i = map.wrap_cell(Hex.neighbor(u, k))
		var pk: Vector2 = center + CORNERS[k]
		if map.in_bounds(n_prev) and map.in_bounds(n_next) and water != _is_water(n_prev) and _is_water(n_prev) == _is_water(n_next):
			var a: Vector2 = pk + (center + CORNERS[(k + 5) % 6] - pk) * COAST_CUT
			var b: Vector2 = pk + (center + CORNERS[(k + 1) % 6] - pk) * COAST_CUT
			var curve: PackedVector2Array = _corner_curve(a, pk, b)
			# Water lies toward the corner for a land cell, away from it for a water cell.
			_coast_stroke(ci, curve, pk, not water)
	if water:
		return
	for d: int in 6:
		var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
		if not _is_water(n):
			continue
		var p0: Vector2 = center + CORNERS[d]
		var p1: Vector2 = center + CORNERS[(d + 1) % 6]
		var seg := PackedVector2Array([p0.lerp(p1, COAST_CUT), p1.lerp(p0, COAST_CUT)])
		var mid: Vector2 = (p0 + p1) / 2.0
		_coast_stroke(ci, seg, mid + (mid - center), true)


## Surf on the water side, then a sand line on the land side.
func _coast_stroke(ci: CanvasItem, pts: PackedVector2Array, water_point: Vector2, toward: bool) -> void:
	var foam := PackedVector2Array()
	var sand := PackedVector2Array()
	for pt: Vector2 in pts:
		var nrm: Vector2 = (water_point - pt).normalized() if toward else (pt - water_point).normalized()
		foam.append(pt + nrm * 1.2)
		sand.append(pt - nrm * 0.6)
	ci.draw_polyline(foam, FOAM, 1.2)
	ci.draw_polyline(sand, SAND_DARK, 2.4)
	ci.draw_polyline(sand, SAND, 1.4)


## The cells of a chunk: [cell, cell, center] (chunks hold the map's own cells;
## wrapped copies reuse the same texture).
func _chunk_cells(key: Vector2i) -> Array:
	var cells: Array = []
	for y: int in range(key.y * CHUNK, mini(map.height, key.y * CHUNK + CHUNK)):
		for x: int in range(key.x * CHUNK, mini(map.width, key.x * CHUNK + CHUNK)):
			var u := Vector2i(x, y)
			cells.append([u, u, cell_center(u)])
	return cells


## What stands on the ground (trees, peaks, decals; sorted top to bottom so
## nearer things overlap farther ones), then improvements and roads.
func _draw_overlay_chunk(ch: MapChunk, cells: Array) -> void:
	var items: Array = []
	for e: Array in cells:
		_collect_features(e[0], e[1], e[2], items)
	items.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for it: Array in items:
		ch.draw_texture(it[1] as Texture2D, it[2] as Vector2)
	for e4: Array in cells:
		_draw_improvements(e4[0], e4[1], e4[2])
	if not map.volcanoes.is_empty():
		for ev: Array in cells:
			if map.volcanoes.has(ev[1]) and not bool(map.land_lookup.get(map.terrain_at(ev[1]), false)):
				_draw_sea_volcano(ev[2])


## An underwater volcano: a dark vent ring with rising bubbles.
func _draw_sea_volcano(center: Vector2) -> void:
	_ci.draw_circle(center + Vector2(0, 2), 7.0, Color(0.08, 0.1, 0.2, 0.55))
	_ci.draw_arc(center + Vector2(0, 2), 7.0, 0.0, TAU, 16, Color(0.6, 0.25, 0.15, 0.8), 1.5)
	_ci.draw_circle(center + Vector2(0, 2), 2.5, Color(0.9, 0.4, 0.1, 0.8))
	for k: int in 3:
		_ci.draw_arc(center + Vector2(-3.0 + float(k) * 3.0, -4.0 - float(k) * 3.0), 1.5, 0.0, TAU, 8, Color(0.85, 0.95, 1.0, 0.8), 1.0)


const TREE_DX: float = 6.0
const TREE_DY: float = 5.0


func _h01(a: int, b: int, salt: int) -> float:
	return float(absi(hash(Vector3i(a, b, salt))) % 10000) / 10000.0


## Adds [sort y, texture, top-left] for a cell's features to `out`.
## Trees sit on a jittered grid in world space, so a forest continues across
## cells and thins out toward non-forest neighbors. Peaks cluster near the
## center, and a shared peak on the edge joins neighbors into a range.
func _collect_features(u: Vector2i, c: Vector2i, center: Vector2, out: Array) -> void:
	var nw: String = str(map.natural_wonders.get(c, ""))
	if not nw.is_empty():
		var ntex: Texture2D = SpriteBank.get_texture("natural_wonders", nw, "sprite")
		if ntex != null:
			out.append([center.y + 0.5, ntex, (center - ntex.get_size() / 2.0).round()])
			return
	var tid: String = map.terrain_at(c)
	var f: Dictionary = art.features.get(tid, {})
	if f.is_empty():
		return
	var sprites: Array = f["sprites"]
	var cc: Vector2 = cell_center(c)
	var shift: Vector2 = center - cc
	match str(f["kind"]):
		"trees":
			var density: float = float(f["density"])
			var open_edges: Array[int] = []
			for d: int in 6:
				var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
				if not map.in_bounds(n) or str((art.features.get(map.terrain_at(n), {}) as Dictionary).get("kind", "")) != "trees":
					open_edges.append(d)
			var i0: int = floori((cc.x - W / 2.0) / TREE_DX) - 1
			var i1: int = ceili((cc.x + W / 2.0) / TREE_DX) + 1
			var j0: int = floori((cc.y - H / 2.0) / TREE_DY) - 1
			var j1: int = ceili((cc.y + H / 2.0) / TREE_DY) + 1
			for j: int in range(j0, j1 + 1):
				for i: int in range(i0, i1 + 1):
					var p := Vector2(float(i) * TREE_DX + _h01(i, j, 1) * TREE_DX * 0.8, float(j) * TREE_DY + _h01(i, j, 2) * TREE_DY * 0.8)
					var local: Vector2 = p - cc
					if not TileArt.inside(local.x + W / 2.0, local.y + H / 2.0):
						continue
					if _h01(i, j, 3) > density:
						continue
					var near_open := false
					for d2: int in open_edges:
						var a: Vector2 = CORNERS[d2]
						var b: Vector2 = CORNERS[(d2 + 1) % 6]
						if _seg_dist(local, a, b) < 4.0:
							near_open = true
					if near_open and _h01(i, j, 4) > 0.25:
						continue
					var tex: Texture2D = sprites[int(_h01(i, j, 5) * float(sprites.size())) % sprites.size()]
					var ts: Vector2 = tex.get_size()
					out.append([p.y + shift.y, tex, (p + shift - Vector2(ts.x / 2.0, ts.y - 1.0)).round()])
		"peaks":
			var spots: Array[Vector2] = [Vector2(-6, 3), Vector2(6, 5), Vector2(0, -3)]
			for k: int in mini(int(f["count"]), spots.size()):
				var jit := Vector2(_h01(c.x, c.y, 10 + k) * 4.0 - 2.0, _h01(c.x, c.y, 20 + k) * 3.0 - 1.5)
				var tex2: Texture2D = sprites[int(_h01(c.x, c.y, 30 + k) * float(sprites.size())) % sprites.size()]
				var p2: Vector2 = center + spots[k] + jit
				var ts2: Vector2 = tex2.get_size()
				out.append([p2.y, tex2, (p2 - Vector2(ts2.x / 2.0, ts2.y - 1.0)).round()])
			# Ridges: one smaller peak on the edge toward a neighbor of the same kind.
			for d3: int in 3:
				var n3: Vector2i = map.wrap_cell(Hex.neighbor(u, d3))
				if map.in_bounds(n3) and str((art.features.get(map.terrain_at(n3), {}) as Dictionary).get("kind", "")) == "peaks":
					var mid: Vector2 = center + (CORNERS[d3] + CORNERS[(d3 + 1) % 6]) / 2.0
					var tex3: Texture2D = sprites[0]
					var ts3: Vector2 = tex3.get_size()
					out.append([mid.y + 4.0, tex3, (mid + Vector2(0, 4) - Vector2(ts3.x / 2.0, ts3.y - 1.0)).round()])
		"decal":
			var tex4: Texture2D = sprites[0]
			out.append([center.y, tex4, (center - tex4.get_size() / 2.0).round()])


func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab: Vector2 = b - a
	var t: float = clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return p.distance_to(a + ab * t)


## The part of the world (in map pixels) on screen.
func view_rect() -> Rect2:
	return _view_rect()


func _view_rect() -> Rect2:
	var inv: Transform2D = get_global_transform_with_canvas().affine_inverse()
	var vp: Rect2 = get_viewport_rect()
	var a: Vector2 = inv * vp.position
	var b: Vector2 = inv * vp.end
	return Rect2(a, b - a).abs()


func _unhandled_input(event: InputEvent) -> void:
	if map == null:
		return
	var motion := event as InputEventMouseMotion
	if motion != null:
		var c: Vector2i = cell_at(get_local_mouse_position())
		if c != hovered:
			hovered = c
			cell_hovered.emit(c)
			queue_redraw()
		_mouse_inside = true
		_update_banner_hover()
	var button := event as InputEventMouseButton
	if interactive and button != null and button.pressed and button.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		var c2: Vector2i = cell_at(get_local_mouse_position())
		if map.in_bounds(c2):
			cell_pressed.emit(c2, button.button_index)
			get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_MOUSE_EXIT:
		_mouse_inside = false
		_update_banner_hover()


## City id of the banner under the mouse, or -1.
func _banner_at(p: Vector2) -> int:
	if not _mouse_inside:
		return -1
	for i: int in range(_banner_rects.size() - 1, -1, -1):
		var e: Array = _banner_rects[i]
		if (e[0] as Rect2).has_point(p):
			return int(e[1])
	return -1


func _update_banner_hover() -> void:
	var b: int = _banner_at(get_local_mouse_position())
	if b != _hovered_banner:
		_hovered_banner = b
		queue_redraw()


# ---------------------------------------------------------------- drawing

func _vis(cell: Vector2i) -> int:
	if world == null or viewer < 0:
		return Player.VIS_VISIBLE
	return world.player(viewer).visibility[map.index_of(cell)]


func _draw() -> void:
	var _t0: int = Time.get_ticks_usec()
	_draw_main()
	prof_main_us += Time.get_ticks_usec() - _t0


func _draw_main() -> void:
	if map == null or data == null:
		return
	var view: Rect2 = _view_rect().grow(W * 2.0)
	# Ground, what stands on it, and the per-turn state (fog, borders, tints,
	# resources, districts) come from baked chunk textures behind this node.
	_update_chunks(view)
	_view_cache = view
	# Reachable cells, attack targets and city sites for the selected unit.
	for rc: Vector2i in reach:
		var t: int = int(reach[rc])
		for pos: Vector2 in _copies(rc):
			draw_colored_polygon(hex_points(pos, 0.06), Color(0.45, 0.95, 0.4, 0.22) if t == 1 else Color(0.4, 0.7, 1.0, 0.13))
			for d: int in 6:
				var n: Vector2i = map.wrap_cell(Hex.neighbor(rc, d))
				if int(reach.get(n, 0)) != t and not (t == 2 and int(reach.get(n, 0)) == 1):
					draw_line(pos + CORNERS[d] * 0.94, pos + CORNERS[(d + 1) % 6] * 0.94,
						Color(0.55, 1.0, 0.5, 0.9) if t == 1 else Color(0.5, 0.75, 1.0, 0.6), 1.5)
	for tc: Vector2i in targets:
		for pos2: Vector2 in _copies(tc):
			var tp: PackedVector2Array = hex_points(pos2, 0.1)
			tp.append(tp[0])
			draw_polyline(tp, Color(1, 0.25, 0.2), 2.5)
	for sc: Vector2i in sites:
		for pos3: Vector2 in _copies(sc):
			draw_circle(pos3 + Vector2(0, -H * 0.22), 3.5, Color.BLACK)
			draw_circle(pos3 + Vector2(0, -H * 0.22), 2.5, Color("#ffd86b"))
	for hc: Vector2i in highlights:
		var col: Color = highlights[hc]
		for pos4: Vector2 in _copies(hc):
			var hp: PackedVector2Array = hex_points(pos4, 0.12)
			draw_colored_polygon(hp, Color(col, 0.35))
			hp.append(hp[0])
			draw_polyline(hp, col, 2.0)
	_ci = self
	# Tile labels of the display mode (trade on worked tiles, deposit amounts).
	if not overlay.is_empty() and world != null:
		_worked_cache = {}
		if overlay == "trade":
			for wc: City in world.cities.values():
				if wc.owner == viewer or viewer < 0:
					for wcell: Vector2i in wc.worked:
						_worked_cache[wcell] = true
		for e: Array in _view_cells(view):
			if _vis(e[1]) != Player.VIS_UNKNOWN and world.city_at(e[1]) == null:
				_draw_tile_mark(e[1], e[2])
	if world != null:
		var shown: Array = []   # [city, position]
		for city: City in world.cities.values():
			if _vis(city.cell) == Player.VIS_UNKNOWN:
				continue
			for pos5: Vector2 in _copies(city.cell):
				shown.append([city, pos5])
				_draw_city(pos5, city)
		var unit_rects: Array[Rect2] = []
		if show_units:
			unit_rects = _unit_rects()
		_banner_rects = []
		for sh: Array in shown:
			var lc: City = sh[0]
			_draw_city_label((sh[1] as Vector2) + Vector2(0, 13), lc, world.player(lc.owner).color, unit_rects)
		_label_alpha = 1.0
		# The view may have moved under a still mouse.
		var hb: int = _banner_at(get_local_mouse_position())
		if hb != _hovered_banner:
			_hovered_banner = hb
			queue_redraw.call_deferred()
		if overlay == "trade":
			_draw_trade_routes()
		if not overlay.is_empty():
			for sh2: Array in shown:
				_draw_overlay_mark((sh2[0] as City).cell, sh2[1])
	elif not map.starts.is_empty():
		for st: Dictionary in map.starts:
			var stc := Vector2i(int(st["x"]), int(st["y"]))
			for pos6: Vector2 in _copies(stc):
				_draw_start(pos6, str(st.get("civ", "")))
	_draw_path_copies()
	if map.in_bounds(hovered):
		for pos7: Vector2 in _copies(hovered):
			var hp2: PackedVector2Array = hex_points(pos7)
			hp2.append(hp2[0])
			draw_polyline(hp2, Color(1, 1, 1, 0.7), 1.5)
	if map.in_bounds(selected_cell):
		for pos8: Vector2 in _copies(selected_cell):
			var hp3: PackedVector2Array = hex_points(pos8, 0.05)
			hp3.append(hp3[0])
			draw_polyline(hp3, Color(1, 0.9, 0.2), 2.0)
	# Units last: always on top of tiles, cities, banners, labels and paths.
	if world != null and show_units:
		var cells_with_units: Dictionary = {}
		for un: Unit in world.units.values():
			cells_with_units[un.cell] = true
		for uc: Vector2i in cells_with_units:
			if _vis(uc) != Player.VIS_VISIBLE:
				continue
			for pos9: Vector2 in _copies(uc):
				_draw_units(pos9, uc)


var _view_cache := Rect2()


## Centers of the on-screen copies of a cell (several on maps that wrap).
func _copies(c: Vector2i) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var base: Vector2 = cell_center(c)
	if not map.wrap_x:
		if _view_cache.grow(W).has_point(base):
			out.append(base)
		return out
	var ww: float = world_width()
	var k0: int = floori((_view_cache.position.x - W - base.x) / ww)
	var k1: int = ceili((_view_cache.end.x + W - base.x) / ww)
	for k: int in range(k0, k1 + 1):
		var p: Vector2 = base + Vector2(ww * float(k), 0.0)
		if _view_cache.grow(W).has_point(p):
			out.append(p)
	return out


func _view_cells(view: Rect2) -> Array:
	var y0: int = maxi(0, int(floor((view.position.y - H) / STEP)))
	var y1: int = mini(map.height - 1, int(ceil(view.end.y / STEP)))
	var x0: int = int(floor(view.position.x / W)) - 1
	var x1: int = int(ceil(view.end.x / W)) + 1
	if not map.wrap_x:
		x0 = maxi(0, x0)
		x1 = mini(map.width - 1, x1)
	var cells: Array = []
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			var u := Vector2i(x, y)
			cells.append([u, map.wrap_cell(u), cell_center(u)])
	return cells


## The selected unit's route: starts at the unit's own tile (the path itself
## holds only the steps after it) and follows the path step by step, so it
## stays continuous across the wrap seam.
func _draw_path_copies() -> void:
	if path.is_empty():
		return
	var ww: float = world_width()
	var origin: Vector2i = path[0]
	var from_unit: bool = false
	var su: Unit = world.unit(selected_unit) if world != null and selected_unit >= 0 else null
	if su != null and su.cell != path[0] and map.distance(su.cell, path[0]) == 1:
		origin = su.cell
		from_unit = true
	for start: Vector2 in _copies(origin):
		var prev: Vector2 = start
		for i: int in path.size():
			var p: Vector2 = cell_center(path[i])
			if map.wrap_x:
				p.x += ww * roundf((prev.x - p.x) / ww)
			if i > 0 or from_unit:
				draw_line(prev, p, Color(1, 1, 1, 0.6), 2.0)
			draw_circle(p, 3.0 if i < path.size() - 1 else 5.0, Color(1, 1, 1, 0.85))
			if i == path.size() - 1 and not path_label.is_empty():
				draw_circle(p + Vector2(8, -8), 7.0, Color.BLACK)
				draw_string(font, p + Vector2(1, -4), path_label, HORIZONTAL_ALIGNMENT_CENTER, 14, 11, Color("#ffd86b"))
			prev = p
		return


## Per-mode tile labels: trade on worked tiles, remaining deposit amounts.
func _draw_tile_mark(c: Vector2i, center: Vector2) -> void:
	match overlay:
		"trade":
			if _worked_cache.has(c):
				var t: int = MapOverlay.trade_of(world, viewer, c)
				if t > 0:
					_badge(center, str(t), Color("#ffd040"))
		"support":
			# Hatched in the enemy's color: this tile may go over this round.
			if TileLoyalty.flip_chance(world, c) > 0.0:
				var pc: Color = world.player(int(world.tile_pull[c])).color
				for i: int in range(-3, 4):
					var o := Vector2(float(i) * 5.0, 0.0)
					var a: Vector2 = center + o + Vector2(-5, 8)
					var b: Vector2 = center + o + Vector2(5, -8)
					if TileArt.inside(a.x - center.x + W / 2.0, a.y - center.y + H / 2.0) and TileArt.inside(b.x - center.x + W / 2.0, b.y - center.y + H / 2.0):
						_ci.draw_line(a, b, Color(pc, 0.85), 1.5)
		"resources":
			if Deposits.visible_resource(world, viewer, c).is_empty():
				return
			var amount: int = Deposits.amount_of(world, c)
			if amount >= 0:
				_badge(center + Vector2(-W * 0.22, H * 0.2), str(amount), Color("#ffe6a0"))


## Per-mode city labels: city trade, religion and holy cities, support.
func _draw_overlay_mark(c: Vector2i, center: Vector2) -> void:
	var city: City = world.city_at(c)
	if city == null:
		return
	match overlay:
		"trade":
			if city.owner == viewer:
				var rep: Dictionary = Economy.compute(world, city)
				_badge(center + Vector2(0, -H * 0.62), "$%d" % int(rep["totals"].get("trade", 0)), Color("#ffd040"))
		"religion":
			var rcol: Color = MapOverlay.religion_color(world, city.religion)
			if rcol.a > 0.0:
				draw_circle(center + Vector2(-11, -11), 4.5, Color.BLACK)
				draw_circle(center + Vector2(-11, -11), 3.5, rcol)
			for rid: String in world.religions:
				if int(world.religions[rid].get("holy_city", -1)) == city.id:
					var hp: PackedVector2Array = hex_points(center, 0.02)
					hp.append(hp[0])
					draw_polyline(hp, Color(1, 1, 1, 0.95), 2.0)
					_badge(center + Vector2(0, -H * 0.62), "+", Color.WHITE)
		"support":
			var scol: Color = MapOverlay.support_color(world, city.support)
			_badge(center + Vector2(0, -H * 0.62), "%d" % city.support, scol)


func _badge(at: Vector2, text: String, col: Color) -> void:
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
	var r := Rect2(at - Vector2(w / 2.0 + 2.0, 6.0), Vector2(w + 4.0, 11.0))
	_ci.draw_rect(r, Color(0, 0, 0, 0.75))
	_ci.draw_string(font, Vector2(r.position.x + 2.0, r.position.y + 9.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, col)


func _draw_improvements(u: Vector2i, c: Vector2i, center: Vector2) -> void:
	_draw_bridge(u, c, center)
	_draw_road(u, c, center)
	_draw_pipelines(u, c, center)
	_draw_power(u, c, center)
	_draw_land_improvement(c, center)
	_draw_watch_post(c, center)


## A signal fire or watchtower in the upper corner of the tile, over the
## fields; a burning one (it saw an enemy or got the signal) shows its fire.
func _draw_watch_post(c: Vector2i, center: Vector2) -> void:
	var post: String = map.improvement_at(c, WatchPosts.LAYER)
	if post.is_empty():
		return
	var lit: bool = world != null and WatchPosts.is_lit(world, c)
	var tex: Texture2D = SpriteBank.get_texture("improvements", post, "lit" if lit else "sprite")
	if tex == null:
		tex = SpriteBank.get_texture("improvements", post)
	if tex != null:
		_ci.draw_texture(tex, center - Vector2(W, H) / 2.0)
	else:
		_ci.draw_rect(Rect2(center + Vector2(4, -10), Vector2(4, 8)), Color.html(str(data.find("improvements", post).get("color", "#ffffff"))))


func _draw_land_improvement(c: Vector2i, center: Vector2) -> void:
	var land: String = map.improvement_at(c, "land")
	if land.is_empty():
		return
	var itex: Texture2D = SpriteBank.get_texture("improvements", land)
	if itex != null:
		_ci.draw_texture(itex, center - Vector2(W, H) / 2.0)
		return
	var imp: Dictionary = data.find("improvements", land)
	var col := Color.html(str(imp.get("color", "#ffffff")))
	if bool(imp.get("requires_water", false)):
		for i: int in 3:
			var y: float = center.y - 6.0 + float(i) * 5.0
			_ci.draw_line(Vector2(center.x - 8.0, y), Vector2(center.x + 8.0, y), Color(col, 0.8), 1.0)
	else:
		_ci.draw_rect(Rect2(center + Vector2(-9, 3), Vector2(6, 5)), Color.BLACK)
		_ci.draw_line(center + Vector2(-9, 3), center + Vector2(-4, 0), col, 1.5)


const RIVER_COLOR: Color = Color("#3f7fe0")
const RIVER_BANK: Color = Color("#24508c")
var _blend_cache: Dictionary = {}
var _ci: CanvasItem = self   # where the tile feature functions draw (see draw_tile_features)


## Draws a cell's soft terrain edges, river, bridge, road and land improvement
## onto another canvas item (the city view), in map pixels around `center`.
## Call it from that item's _draw with draw_set_transform to scale.
func draw_tile_features(ci: CanvasItem, u: Vector2i, c: Vector2i, center: Vector2) -> void:
	_ci = ci
	_draw_fringes(u, c, center)
	_draw_coast_fill(ci, u, c, center)
	_draw_coast_line(ci, u, c, center)
	if map.has_river(c):
		_draw_river(u, c, center)
	var items: Array = []
	_collect_features(u, c, center, items)
	items.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for it: Array in items:
		ci.draw_texture(it[1] as Texture2D, it[2] as Vector2)
	_draw_improvements(u, c, center)
	_ci = self


## Soft edges: every neighbor of the same kind (land or water) with a higher
## blend_priority spreads a ragged strip of its own ground into this cell along
## the shared edge, textured by world position so it continues the neighbor's
## pattern. The strip tapers to nothing at the hex corners.
func _draw_fringes(u: Vector2i, cb: Vector2i, center: Vector2) -> void:
	var tb: String = map.terrain_at(cb)
	var pb: int = _priority(tb)
	var water: bool = _is_water(cb)
	for d: int in 6:
		var nb: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
		if not map.in_bounds(nb) or _is_water(nb) != water:
			continue
		var tn: String = map.terrain_at(nb)
		if tn == tb or _priority(tn) <= pb:
			continue
		var tex: Texture2D = art.ground_any(tn)
		if tex == null:
			continue
		var poly: PackedVector2Array = _fringe_poly(cb, nb, center, d)
		_ci.draw_colored_polygon(poly, Color.WHITE, _world_uvs(poly, cell_center(cb) - center, tex), tex)


func _priority(terrain_id: String) -> int:
	if not _blend_cache.has(terrain_id):
		_blend_cache[terrain_id] = int(data.find("terrain", terrain_id).get("blend_priority", 0))
	return int(_blend_cache[terrain_id])


const FRINGE_DEPTH: float = 6.0
const FRINGE_STEPS: int = 10


## The ragged strip polygon along edge d of a cell (deterministic per edge).
func _fringe_poly(c: Vector2i, n: Vector2i, center: Vector2, d: int, depth: float = FRINGE_DEPTH) -> PackedVector2Array:
	var a: Vector2 = center + CORNERS[d]
	var b: Vector2 = center + CORNERS[(d + 1) % 6]
	var inward: Vector2 = (center - (a + b) / 2.0).normalized()
	var seed_: int = hash(Vector4i(c.x, c.y, n.x, n.y))
	var pts := PackedVector2Array()
	for i: int in FRINGE_STEPS + 1:
		pts.append(a.lerp(b, float(i) / float(FRINGE_STEPS)))
	for j: int in range(FRINGE_STEPS - 1, 0, -1):
		var t: float = float(j) / float(FRINGE_STEPS)
		var taper: float = pow(sin(PI * t), 0.6)
		var r: float = float(absi(hash(seed_ + j * 7919)) % 1000) / 1000.0
		pts.append(a.lerp(b, t) + inward * depth * taper * (0.45 + 0.55 * r))
	return pts


## Ragged strips of `col` along the edges of a cell that face a neighbor with
## visibility `toward`: a wide faint one and a narrow full one.
func _fog_edges(u: Vector2i, c: Vector2i, center: Vector2, toward: int, col: Color) -> void:
	for d: int in 6:
		var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
		if not map.in_bounds(n) or _vis(n) != toward:
			continue
		_ci.draw_colored_polygon(_fringe_poly(c, n, center, d, 9.0), Color(col, col.a * 0.45))
		_ci.draw_colored_polygon(_fringe_poly(c, n, center, d, 4.5), col)


func _world_uvs(pts: PackedVector2Array, shift: Vector2, tex: Texture2D) -> PackedVector2Array:
	var uvs := PackedVector2Array()
	var gs: Vector2 = tex.get_size()
	for pt: Vector2 in pts:
		uvs.append((pt + shift) / gs)
	return uvs


const STREAM_COLOR: Color = Color("#6aa8f0")


## Width of the river leaving a cell: a thin stream at the source, up to 4 px
## for big rivers (by the river cells upstream).
func _river_width(cell: Vector2i) -> float:
	var size: int = maxi(1, map.river_size(cell))
	return 1.2 + minf(3.0, log(float(size)) / log(2.0) * 0.7)


## A river cell: one half-curve from each inflowing edge and to the outflowing
## edge, meeting at the center. Each edge is drawn with the width of the
## upstream cell, so both cells agree where they meet.
func _draw_river(u: Vector2i, c: Vector2i, center: Vector2) -> void:
	var nxt: Vector2i = map.rivers[c]
	var ends: Array = []   # [edge point, width]
	for d: int in 6:
		var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
		var mid: Vector2 = center + (CORNERS[d] + CORNERS[(d + 1) % 6]) / 2.0
		if n == nxt and nxt != c:
			ends.append([mid, _river_width(c)])
		elif map.rivers.has(n) and map.rivers[n] == c:
			ends.append([mid, _river_width(n)])
	if ends.is_empty():
		_ci.draw_circle(center, 2.5, RIVER_COLOR)
		return
	# Each cell meanders its own way: a seeded bend point near the center and
	# seeded curve lengths. Every end still leaves its edge at the middle and
	# straight across it, so neighboring cells join without seams.
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(c) ^ 0x5eed
	var two: bool = ends.size() == 2
	var stream: bool = map.river_size(c) <= 2
	var bend: Vector2 = center
	var along := Vector2.ZERO
	# Under a bridge the river keeps to the middle so the deck spans it.
	var sway: float = 1.0 if map.improvement_at(c, "bridge").is_empty() else 0.25
	if two:
		var chord: Vector2 = (ends[1][0] as Vector2) - (ends[0][0] as Vector2)
		along = chord.normalized()
		var side := Vector2(-along.y, along.x)
		bend = center + (side * rng.randf_range(-7.0, 7.0) + along * rng.randf_range(-3.0, 3.0)) * sway
		along = along.rotated(rng.randf_range(-0.8, 0.8)) * rng.randf_range(3.0, 8.0)
	else:
		# A source wanders off toward the hills; a junction stays near the middle.
		var reach: float = 6.0 if ends.size() == 1 else 2.5
		bend = center + Vector2(rng.randf_range(-reach, reach), rng.randf_range(-reach, reach)) * sway
	var curves: Array = []   # [points, width]
	for k: int in ends.size():
		var p0: Vector2 = ends[k][0]
		var inward: Vector2 = (center - p0).normalized() * rng.randf_range(3.0, 7.5)
		var tangent: Vector2 = Vector2.ZERO
		if two:
			tangent = along if k == 1 else -along
		else:
			tangent = (p0 - bend).normalized().rotated(rng.randf_range(-1.4, 1.4)) * rng.randf_range(2.0, 6.0)
		var pts := PackedVector2Array()
		for i: int in 13:
			var t: float = float(i) / 12.0
			var mt: float = 1.0 - t
			pts.append(p0 * mt * mt * mt + (p0 + inward) * 3.0 * mt * mt * t + (bend + tangent) * 3.0 * mt * t * t + bend * t * t * t)
		curves.append([pts, float(ends[k][1])])
	for pass_i: int in 2:
		var grow: float = (1.0 if stream else 2.0) if pass_i == 0 else 0.0
		var col: Color = RIVER_BANK if pass_i == 0 else (STREAM_COLOR if stream else RIVER_COLOR)
		for cv: Array in curves:
			var w: float = float(cv[1]) + grow
			_ci.draw_polyline(cv[0] as PackedVector2Array, col, w)
			_ci.draw_circle(bend, w / 2.0, col)
		if not two:
			_ci.draw_circle(bend, (_river_width(c) + grow) / 2.0 + (0.0 if stream else 0.5), col)
	# Mouths into the sea: a delta of branches or a wide estuary.
	var sea: Vector2i = map.mouth_water(c)
	if sea.x >= 0 and _is_sea(sea):
		var out_d := -1
		for d2: int in 6:
			if map.wrap_cell(Hex.neighbor(u, d2)) == sea:
				out_d = d2
		if out_d >= 0:
			if map.deltas.has(c):
				_draw_delta(u, center, bend, out_d, rng)
			elif map.river_size(c) >= 4:
				_draw_estuary(center, bend, out_d)


## A delta: thinner branches from the bend to every other edge facing the sea,
## with sandbars and reeds between them.
func _draw_delta(u: Vector2i, center: Vector2, bend: Vector2, out_d: int, rng: RandomNumberGenerator) -> void:
	for d: int in 6:
		if d == out_d:
			continue
		var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
		if map.in_bounds(n) and _is_sea(n):
			var p0: Vector2 = center + (CORNERS[d] + CORNERS[(d + 1) % 6]) / 2.0
			var inward: Vector2 = (center - p0).normalized() * rng.randf_range(2.0, 5.0)
			var pts := PackedVector2Array()
			for i: int in 11:
				var t: float = float(i) / 10.0
				var mt: float = 1.0 - t
				pts.append(p0 * mt * mt * mt + (p0 + inward) * 3.0 * mt * mt * t + bend.lerp(p0, 0.3) * 3.0 * mt * t * t + bend * t * t * t)
			_ci.draw_polyline(pts, RIVER_BANK, 3.8)
			_ci.draw_polyline(pts, RIVER_COLOR, 2.2)
	for k: int in 7:
		var dot: Vector2 = bend + Vector2(rng.randf_range(-8.0, 8.0), rng.randf_range(-8.0, 8.0))
		if TileArt.inside(dot.x - center.x + W / 2.0, dot.y - center.y + H / 2.0):
			_ci.draw_rect(Rect2(dot.round(), Vector2(1, 1)), Color("#d8c878") if k % 2 == 0 else Color("#5c9a34"))


## Salt water (any sea, not a lake).
func _is_sea(cell: Vector2i) -> bool:
	return not map.is_land_index(map.index_of(cell)) and map.terrain_at(cell) != "lake"


## An estuary: the river widens into a funnel where it meets the sea.
func _draw_estuary(center: Vector2, bend: Vector2, out_d: int) -> void:
	var a: Vector2 = center + CORNERS[out_d]
	var b: Vector2 = center + CORNERS[(out_d + 1) % 6]
	var mid: Vector2 = (a + b) / 2.0
	var along: Vector2 = (b - a).normalized()
	var axis: Vector2 = (mid - bend).normalized()
	var side := Vector2(-axis.y, axis.x)
	var w0: float = 1.5
	var w1: float = (b - a).length() * 0.42
	_ci.draw_colored_polygon(PackedVector2Array([bend - side * (w0 + 1.0), mid - along * (w1 + 1.0), mid + along * (w1 + 1.0), bend + side * (w0 + 1.0)]), RIVER_BANK)
	_ci.draw_colored_polygon(PackedVector2Array([bend - side * w0, mid - along * w1, mid + along * w1, bend + side * w0]), RIVER_COLOR)


## A bridge deck toward every road leaving a bridged river cell.
func _draw_bridge(u: Vector2i, c: Vector2i, center: Vector2) -> void:
	var bid: String = map.improvement_at(c, "bridge")
	if bid.is_empty():
		return
	for d: int in 6:
		var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
		var linked: bool = not map.improvement_at(n, "road").is_empty() or (world != null and world.city_at(n) != null)
		if linked and not (map.rivers.get(c) == n or (map.rivers.has(n) and map.rivers[n] == c)):
			var tex: Texture2D = SpriteBank.get_texture("improvements", bid, "deck_%d" % d)
			if tex != null:
				_ci.draw_texture(tex, center - Vector2(W, H) / 2.0)


## Roads use pre-drawn sprites per road type and set of connected neighbors
## (mask_NN.png, bit d = a road toward direction d), so joins are seamless.
## A city links to every neighboring road and shows the best type around it.
func _draw_road(u: Vector2i, c: Vector2i, center: Vector2) -> void:
	var road: String = map.improvement_at(c, "road")
	var is_city: bool = world != null and world.city_at(c) != null
	if road.is_empty() and not is_city:
		return
	var mask := 0
	var best: String = road
	for d: int in 6:
		var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
		if not map.in_bounds(n):
			continue
		var n_road: String = map.improvement_at(n, "road")
		var n_city: bool = world != null and world.city_at(n) != null
		if n_road.is_empty() and not (n_city and not is_city):
			continue
		mask |= 1 << d
		if is_city and road.is_empty() and data.index_of("improvements", n_road) > data.index_of("improvements", best):
			best = n_road
	if best.is_empty():
		if mask == 0:
			return
		best = "road"
	var tex: Texture2D = SpriteBank.get_texture("improvements", best, "mask_%02d" % mask)
	if tex != null:
		_ci.draw_texture(tex, center - Vector2(W, H) / 2.0)
		return
	var col := Color.html(str(data.find("improvements", best).get("color", "#7a5530")))
	for d2: int in 6:
		if mask & (1 << d2):
			_ci.draw_line(center, center + (CORNERS[d2] + CORNERS[(d2 + 1) % 6]) / 2.0, col, 2.0)


## Oil (dark) and gas (yellow) pipes: a pipe from the center toward every
## neighbor with a pipe of the same kind or a city, side by side when both share
## the tile; a valve on a deposit or a lone segment. Subsea pipes are drawn
## fainter and dashed, as seen through the water.
const PIPE_STYLES: Dictionary = {
	"pipeline_oil": [Color("#16110c"), Color("#6a5a48"), Vector2(-1.5, -1.0)],
	"pipeline_gas": [Color("#8a7410"), Color("#f4e070"), Vector2(1.5, 1.0)],
}


## Power plants among the fields (sprite of the power layer) and power lines:
## thin wires toward every neighbor with a line, a plant or a city, with a
## small pylon on the tile.
func _draw_power(u: Vector2i, c: Vector2i, center: Vector2) -> void:
	var plant: String = map.improvement_at(c, "power")
	if not plant.is_empty():
		var ptex: Texture2D = SpriteBank.get_texture("improvements", plant)
		if ptex != null:
			_ci.draw_texture(ptex, center - Vector2(W, H) / 2.0)
		else:
			_ci.draw_rect(Rect2(center + Vector2(3, -8), Vector2(6, 5)), Color.html(str(data.find("improvements", plant).get("color", "#ffffff"))))
	if map.improvement_at(c, "power_line").is_empty():
		return
	var wire := Color("#d8d8e0")
	var top: Vector2 = center + Vector2(-5, -6)
	for d: int in 6:
		var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
		if not map.in_bounds(n):
			continue
		var linked: bool = not map.improvement_at(n, "power_line").is_empty()
		if not linked and world != null:
			linked = world.city_at(n) != null or not world.district_id_at(n).is_empty()
		if not linked:
			for layer: String in map.improvements_at(n):
				if GameData.int_of(data.find("improvements", str(map.improvements_at(n)[layer])), "power") > 0:
					linked = true
		if linked:
			var edge: Vector2 = center + (CORNERS[d] + CORNERS[(d + 1) % 6]) / 2.0 + Vector2(-5, -6)
			_ci.draw_line(top, edge, Color(0, 0, 0, 0.5), 2.0)
			_ci.draw_line(top, edge, wire, 1.0)
	# Pylon: a narrow lattice tower.
	var base: Vector2 = center + Vector2(-5, 1)
	_ci.draw_line(base + Vector2(-2, 0), top, Color("#505058"), 1.0)
	_ci.draw_line(base + Vector2(2, 0), top, Color("#505058"), 1.0)
	_ci.draw_line(top + Vector2(-3, 1), top + Vector2(3, 1), Color("#505058"), 1.0)


func _draw_pipelines(u: Vector2i, c: Vector2i, center: Vector2) -> void:
	var layers: Dictionary = map.improvements_at(c)
	if layers.is_empty():
		return
	for layer: String in PIPE_STYLES:
		if not layers.has(layer):
			continue
		var style: Array = PIPE_STYLES[layer]
		var dark: Color = style[0]
		var light: Color = style[1]
		var at: Vector2 = center + (style[2] as Vector2)
		var subsea: bool = bool(data.find("improvements", str(layers[layer])).get("subsea", false))
		if subsea:
			dark.a = 0.7
			light.a = 0.6
		var links := 0
		for d: int in 6:
			var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
			if not map.in_bounds(n):
				continue
			var linked: bool = not map.improvement_at(n, layer).is_empty()
			if not linked and world != null:
				linked = world.city_at(n) != null or not world.district_id_at(n).is_empty()
			if not linked:
				continue
			links += 1
			var edge: Vector2 = center + (CORNERS[d] + CORNERS[(d + 1) % 6]) / 2.0 + (style[2] as Vector2)
			if subsea:
				for k: int in 3:
					var a: Vector2 = at.lerp(edge, float(k) / 3.0)
					var b: Vector2 = at.lerp(edge, (float(k) + 0.6) / 3.0)
					_ci.draw_line(a, b, dark, 3.0)
			else:
				_ci.draw_line(at, edge, dark, 3.0)
				_ci.draw_line(at, edge, light, 1.0)
		var on_deposit: bool = not map.resource_at(c).is_empty() and str(data.find("resources", map.resource_at(c)).get("pipeline", "")) == layer.trim_prefix("pipeline_")
		if links == 0 or on_deposit:
			_ci.draw_rect(Rect2(at - Vector2(2.5, 2.5), Vector2(5, 5)), dark)
			_ci.draw_rect(Rect2(at - Vector2(1.5, 1.5), Vector2(3, 3)), light)


func _draw_district(center: Vector2, did: String, city: City, cell: Vector2i = Vector2i(-1, -1)) -> void:
	if did == "wonder" and city != null:
		_draw_wonder(center, str(city.wonder_tiles.get(cell, "")))
		return
	var dtex: Texture2D = SpriteBank.get_texture("districts", did)
	if dtex != null:
		_ci.draw_texture(dtex, center - Vector2(W, H) / 2.0)
	else:
		var dd: Dictionary = data.find("districts", did)
		var col := Color.html(str(dd.get("color", "#cccccc")))
		var pts: PackedVector2Array = hex_points(center, 0.2)
		_ci.draw_colored_polygon(pts, Color(col, 0.75))
		pts.append(pts[0])
		_ci.draw_polyline(pts, Color(0, 0, 0, 0.8), 1.5)
		var glyph: String = str(dd.get("glyph", "?"))
		_ci.draw_string(font, center + Vector2(-W / 2.0, 4.0), glyph, HORIZONTAL_ALIGNMENT_CENTER, W, 10, Color.BLACK)
	if city != null:
		var count := 0
		for b: String in city.buildings:
			if data.find("buildings", b).get("district", "city_center") == did:
				count += 1
		for i: int in count:
			var pip := Rect2(center + Vector2(-6.0 + float(i) * 4.0, 9.0), Vector2(3, 3))
			_ci.draw_rect(pip.grow(1.0), Color.BLACK)
			_ci.draw_rect(pip, Color.WHITE)


## A wonder of the world on its tile: its map sprite, or its icon on a gold plate.
func _draw_wonder(center: Vector2, wid: String) -> void:
	var tex: Texture2D = SpriteBank.get_texture("buildings", wid, "sprite")
	if tex != null:
		_ci.draw_texture(tex, (center - tex.get_size() / 2.0).round())
		return
	var pts: PackedVector2Array = hex_points(center, 0.2)
	_ci.draw_colored_polygon(pts, Color(0.9, 0.75, 0.25, 0.8))
	var icon: Texture2D = SpriteBank.get_texture("buildings", wid, "icon")
	if icon != null:
		_ci.draw_texture_rect(icon, Rect2(center - Vector2(10, 10), Vector2(20, 20)), false)


func _draw_yields(c: Vector2i, center: Vector2) -> void:
	var y: Dictionary
	if world != null:
		y = Economy.tile_yields(world, c, world.player(maxi(0, viewer)), [])
	else:
		y = (data.find("terrain", map.terrain_at(c)).get("yields", {}) as Dictionary).duplicate()
		var rid: String = map.resource_at(c)
		if not rid.is_empty():
			Economy.add_yields(y, data.find("resources", rid).get("bonus", {}))
	_draw_yield_pips(center, y)


## Tile yields as yield icons (half size: 6 map pixels) near the bottom of the hex.
func _draw_yield_pips(center: Vector2, y: Dictionary) -> void:
	UiKit.draw_yield_row(_ci, center + Vector2(0, 7), y, 6.0, font, W - 2.0)

func _owner(c: Vector2i) -> int:
	return world.owner_at(c)


## Border band along every edge between this cell's owner and anyone else. Each
## band is a quad whose ends are mitered at the hex corners: where the border
## turns inside this cell the corner is pulled toward its center, where it runs
## on into a neighbor of the same owner it is pushed away from the foreign cell,
## so bands of neighboring cells meet without gaps.
func _draw_borders(u: Vector2i, c: Vector2i, center: Vector2) -> void:
	var own: int = _owner(c)
	if own < 0 or _vis(c) == Player.VIS_UNKNOWN:
		return
	var col := Color(world.player(own).color, 0.95)
	for d: int in 6:
		var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
		if map.in_bounds(n) and _owner(n) == own:
			continue
		var foreign: Vector2 = cell_center(Hex.neighbor(u, d))
		var a_out: Vector2 = _border_corner(u, own, center, foreign, d, (d + 5) % 6, BORDER_OUT)
		var a_in: Vector2 = _border_corner(u, own, center, foreign, d, (d + 5) % 6, BORDER_IN)
		var b_out: Vector2 = _border_corner(u, own, center, foreign, (d + 1) % 6, (d + 1) % 6, BORDER_OUT)
		var b_in: Vector2 = _border_corner(u, own, center, foreign, (d + 1) % 6, (d + 1) % 6, BORDER_IN)
		_ci.draw_colored_polygon(PackedVector2Array([a_out, b_out, b_in, a_in]), col)


## Volcanic ash: a grey haze with dark specks, thicker while fresh.
func _draw_ash(center: Vector2, turns: int) -> void:
	_ci.draw_colored_polygon(hex_points(center), Color(0.35, 0.33, 0.32, clampf(0.18 + 0.06 * float(turns), 0.2, 0.5)))
	var rng := RandomNumberGenerator.new()
	rng.seed = int(center.x * 7.0 + center.y * 13.0)
	for k: int in 7:
		var p := Vector2(rng.randf_range(-W * 0.35, W * 0.35), rng.randf_range(-H * 0.3, H * 0.3))
		_ci.draw_rect(Rect2(center + p, Vector2(2, 2)), Color(0.15, 0.14, 0.14, 0.7))


## A volcano about to erupt: a column of smoke puffs.
func _draw_smoke(center: Vector2) -> void:
	for k: int in 5:
		var p: Vector2 = center + Vector2(float(k % 2) * 3.0 - 1.5, -H * 0.3 - float(k) * 5.0)
		_ci.draw_circle(p, 3.5 + float(k) * 0.8, Color(0.55, 0.55, 0.55, 0.75 - float(k) * 0.1))


## Climate mode: a light line where the climate zone changes between cells.
func _draw_zone_edges(u: Vector2i, c: Vector2i, center: Vector2) -> void:
	var z: String = Climate.zone_id(world, c)
	for d: int in 3:
		var n: Vector2i = map.wrap_cell(Hex.neighbor(u, d))
		if not map.in_bounds(n) or _vis(n) == Player.VIS_UNKNOWN:
			continue
		if Climate.zone_id(world, n) != z:
			_ci.draw_line(center + CORNERS[d], center + CORNERS[(d + 1) % 6], Color(1, 1, 1, 0.8), 1.5)


const BORDER_OUT: float = 0.03
const BORDER_IN: float = 0.15


## The mitered point near corner `corner` of the cell at depth k (a fraction of
## the corner radius). `side` is the other edge that meets at that corner.
func _border_corner(u: Vector2i, own: int, center: Vector2, foreign: Vector2, corner: int, side: int, k: float) -> Vector2:
	var v: Vector2 = center + CORNERS[corner]
	var n: Vector2i = map.wrap_cell(Hex.neighbor(u, side))
	if map.in_bounds(n) and _owner(n) == own:
		return v + (v - foreign).normalized() * CORNERS[corner].length() * k
	return center + CORNERS[corner] * (1.0 - k)


func _draw_city(center: Vector2, city: City) -> void:
	var col: Color = world.player(city.owner).color
	var r := Rect2(center - Vector2(10, 10), Vector2(20, 20))
	var walled: bool = Modifiers.total(Modifiers.city_effects(world, city), "city_defense_pct") > 0
	var ctex: Texture2D = SpriteBank.get_texture("districts", "city_center", "city_%d" % SpriteBank.city_tier(city.size))
	if ctex != null:
		_draw_box(r, col)
		draw_texture(ctex, r.position)
		var wtex: Texture2D = SpriteBank.get_texture("districts", "city_center", "walls")
		if walled and wtex != null:
			draw_texture(wtex, r.position - Vector2(2, 2))
		elif walled:
			draw_rect(r.grow(2.5), Color(0.2, 0.2, 0.2), false, 2.0)
	else:
		draw_rect(r.grow(1.0), Color.BLACK)
		draw_rect(r, col)
		if walled:
			draw_rect(r.grow(2.5), Color(0.2, 0.2, 0.2), false, 2.0)
	if city.disorder:
		draw_string(font, center + Vector2(-10, -12), "!", HORIZONTAL_ALIGNMENT_CENTER, 20, 14, Color.RED)
	# Unrest alarm: support below the unrest threshold.
	if city.support < world.data.rule_int("support.unrest_below", 30) and (city.owner == viewer or viewer < 0) and _blink:
		draw_circle(center + Vector2(-12, -12), 5.0, Color.BLACK)
		draw_circle(center + Vector2(-12, -12), 4.0, Color("#e04a3a"))
		draw_string(font, center + Vector2(-15, -8), "!", HORIZONTAL_ALIGNMENT_CENTER, 6, 10, Color.WHITE)


## City banner under the city: the population in a block of the owner's
## color, then the name with turns to grow and, for own cities, what is being
## built with its turns; a star marks the capital.
## Fades while hovered or while units stand under it (see BANNER_*_ALPHA).
func _draw_city_label(top: Vector2, city: City, col: Color, unit_rects: Array[Rect2] = []) -> void:
	const FS: int = 9          # text size in map pixels
	const SIZE_FS: int = 14
	const LINE: float = 10.0
	var own: bool = city.owner == viewer or viewer < 0
	var info: Array = _city_turns(city) if own else []
	var line1: String = city.name
	var line2: String = ""
	if own:
		line1 += " : " + (str(info[0]) if int(info[0]) > 0 else "—")
		line2 = str(info[2]) + " : " + (str(info[1]) if int(info[1]) > 0 else "—")
	var text_w: float = font.get_string_size(line1, HORIZONTAL_ALIGNMENT_LEFT, -1, FS).x
	if not line2.is_empty():
		text_w = maxf(text_w, font.get_string_size(line2, HORIZONTAL_ALIGNMENT_LEFT, -1, FS).x)
	var capital: bool = city.has_building(world.palace_id())
	var h: float = LINE * (2.0 if own else 1.0) + 3.0
	var size_w: float = maxf(13.0, font.get_string_size(str(city.size), HORIZONTAL_ALIGNMENT_LEFT, -1, SIZE_FS).x + 5.0)
	var star_w: float = h if capital else 0.0
	var total: float = size_w + text_w + 8.0 + star_w
	var x0: float = round(top.x - total / 2.0)
	var y0: float = round(top.y)
	var rect := Rect2(x0 - 1, y0 - 1, total + 2, h + 2)
	_banner_rects.append([rect, city.id])
	_label_alpha = 1.0
	if city.id == _hovered_banner:
		_label_alpha = BANNER_HOVER_ALPHA
	else:
		for ur: Rect2 in unit_rects:
			if ur.intersects(rect):
				_label_alpha = BANNER_UNITS_ALPHA
				break
	var outline := Color(0.08, 0.05, 0.04, 0.95)
	draw_rect(rect, _fade(outline))
	# Population block in the owner's color.
	var block := Rect2(x0, y0, size_w, h)
	draw_rect(block, _fade(col.darkened(0.15)))
	draw_rect(Rect2(x0, y0, size_w, 1), _fade(col.lightened(0.35)))
	var num_color: Color = Color.BLACK if col.get_luminance() > 0.6 else Color.WHITE
	draw_string(font, Vector2(x0, y0 + h / 2.0 + SIZE_FS * 0.36), str(city.size), HORIZONTAL_ALIGNMENT_CENTER, size_w, SIZE_FS, _fade(num_color))
	# Name and production.
	var tx: float = x0 + size_w
	draw_rect(Rect2(tx, y0, text_w + 8.0, h), _fade(Color(0.22, 0.16, 0.12, 0.88)))
	draw_rect(Rect2(tx, y0, text_w + 8.0, 1), _fade(Color(0.45, 0.36, 0.28, 0.9)))
	var light := Color(0.95, 0.92, 0.84)
	draw_string(font, Vector2(tx + 4.0, y0 + LINE - 1.0), line1, HORIZONTAL_ALIGNMENT_LEFT, -1, FS, _fade(light if own else col.lightened(0.35)))
	if not line2.is_empty():
		draw_rect(Rect2(tx + 3.0, y0 + LINE + 0.5, text_w + 2.0, 1), _fade(Color(0.45, 0.36, 0.28, 0.7)))
		draw_string(font, Vector2(tx + 4.0, y0 + LINE * 2.0), line2, HORIZONTAL_ALIGNMENT_LEFT, -1, FS, _fade(Color(0.85, 0.82, 0.74)))
	# Capital star.
	if capital:
		var sx: float = tx + text_w + 8.0
		draw_rect(Rect2(sx, y0, star_w, h), _fade(Color(0.32, 0.22, 0.14, 0.95)))
		draw_rect(Rect2(sx + 1, y0 + 1, star_w - 2, h - 2), _fade(Color(0.55, 0.42, 0.22)), false, 1.0)
		_draw_star(Vector2(sx + star_w / 2.0, y0 + h / 2.0 + 0.5), h * 0.36)


## A banner color with the current banner fade applied.
func _fade(c: Color) -> Color:
	return Color(c, c.a * _label_alpha)


## Screen boxes (map space) of the unit stacks drawn this frame.
func _unit_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	var cells: Dictionary = {}
	for un: Unit in world.units.values():
		cells[un.cell] = true
	for uc: Vector2i in cells:
		if _vis(uc) != Player.VIS_VISIBLE or _top_unit(uc) == null:
			continue
		var off := Vector2(6, -6) if world.city_at(uc) != null else Vector2.ZERO
		for pos: Vector2 in _copies(uc):
			# Unit box with its frame, plus the shifted box of a stack.
			out.append(Rect2(pos + off - Vector2(10, 13), Vector2(23, 23)))
	return out


func _draw_star(c: Vector2, radius: float) -> void:
	var pts := PackedVector2Array()
	for i: int in 10:
		var a: float = -PI / 2.0 + float(i) * PI / 5.0
		var rr: float = radius if i % 2 == 0 else radius * 0.45
		pts.append(c + Vector2(cos(a), sin(a)) * rr)
	draw_colored_polygon(pts, _fade(Color(0.1, 0.06, 0.02)))
	var inner := PackedVector2Array()
	for p: Vector2 in pts:
		inner.append(c + (p - c) * 0.78)
	draw_colored_polygon(inner, _fade(Color("#ffd23c")))


## [turns to grow, turns to finish production, production name], cached per
## city while its food, shields, size, tiles and order stay the same.
var _turns_cache: Dictionary = {}


func _city_turns(city: City) -> Array:
	var key: String = "%d/%d/%d/%d/%d/%s/%d" % [world.turn, city.food, city.shields, city.size, city.worked.size(), str(city.production.get("id", "")), city.specialist_count()]
	var hit: Array = _turns_cache.get(city.id, [])
	if not hit.is_empty() and hit[0] == key:
		return hit[1]
	var rep: Dictionary = Economy.compute(world, city)
	var grow := 0
	var surplus: int = int(rep["food_surplus"])
	if surplus > 0 and city.size < int(rep["housing"]):
		grow = maxi(1, ceili(float(int(rep["growth_box"]) - city.food) / float(surplus)))
	var build := 0
	var pname := "—"
	if not city.production.is_empty():
		var kind: String = str(city.production["kind"])
		var pid: String = str(city.production["id"])
		var type_name: String = {"unit": "units", "building": "buildings", "district": "districts"}.get(kind, "")
		pname = GameData.text_of(data.find(type_name, pid), "name", lang)
		var cost: int = Economy.cost_of(world, kind, pid)
		var sh: int = int(rep["shield_surplus"])
		if sh > 0:
			build = maxi(1, ceili(float(cost - city.shields) / float(sh)))
	var out: Array = [grow, build, pname]
	_turns_cache[city.id] = [key, out]
	return out


## The unit shown for a cell: the selected one, else the best defender the
## viewer can see; null when none is shown.
func _top_unit(c: Vector2i) -> Unit:
	var top: Unit = null
	for u: Unit in world.units_at(c):
		if u.transport >= 0:
			continue
		if viewer >= 0 and not world.unit_seen_by(u, viewer):
			continue
		if u.id == selected_unit:
			return u
		if top == null or GameData.int_of(world.unit_def(u), "defense") > GameData.int_of(world.unit_def(top), "defense"):
			top = u
	return top


func _draw_units(center: Vector2, c: Vector2i) -> void:
	var list: Array[Unit] = world.units_at(c)
	if list.is_empty():
		return
	var top: Unit = _top_unit(c)
	if top == null:
		return
	if top.id == selected_unit and not _blink:
		return
	var col: Color = world.player(top.owner).color
	var on_city: bool = world.city_at(c) != null
	var off := Vector2(6, -6) if on_city else Vector2.ZERO
	var r := Rect2(center + off - Vector2(9, 9), Vector2(18, 18))
	if list.size() > 1:
		draw_rect(Rect2(r.position + Vector2(3, -3), r.size), Color.BLACK)
		draw_rect(Rect2(r.position + Vector2(3, -3), r.size).grow(-1.0), col.darkened(0.3))
	_draw_box(r, col)
	var utex: Texture2D = SpriteBank.get_texture("units", top.type)
	if utex != null:
		draw_texture(utex, r.position + (r.size - utex.get_size()) / 2.0)
	else:
		var glyph: String = str(world.unit_def(top).get("glyph", "?"))
		draw_string(font, r.position + Vector2(0, 13), glyph, HORIZONTAL_ALIGNMENT_CENTER, 18, 11, Color.BLACK)
	if top.fortified or top.activity == "fortify":
		draw_rect(r.grow(2.0), Color(0.15, 0.15, 0.15), false, 2.0)
	if top.veteran:
		draw_rect(Rect2(r.position + Vector2(14, 1), Vector2(3, 3)), Color(1, 0.9, 0.2))
	if top.activity == "build":
		draw_string(font, r.position + Vector2(0, 27), str(data.find("improvements", top.build_target).get("key", "")), HORIZONTAL_ALIGNMENT_CENTER, 18, 10, Color.WHITE)


## Owner-colored box with a black frame and a light/dark bevel, as behind
## units and cities.
func _draw_box(r: Rect2, col: Color) -> void:
	draw_rect(r.grow(1.0), Color.BLACK)
	draw_rect(r, col)
	draw_rect(Rect2(r.position, Vector2(r.size.x, 1)), col.lightened(0.45))
	draw_rect(Rect2(r.position, Vector2(1, r.size.y)), col.lightened(0.45))
	draw_rect(Rect2(r.position + Vector2(0, r.size.y - 1), Vector2(r.size.x, 1)), col.darkened(0.45))
	draw_rect(Rect2(r.position + Vector2(r.size.x - 1, 0), Vector2(1, r.size.y)), col.darkened(0.45))


func _draw_start(center: Vector2, civ: String) -> void:
	var col := Color.WHITE
	if not civ.is_empty():
		col = Color.html(str(data.find("civilizations", civ).get("color", "#ffffff")))
	draw_circle(center, 8.0, Color.BLACK)
	draw_circle(center, 6.0, col)
	draw_string(font, center + Vector2(-10, 4), "S", HORIZONTAL_ALIGNMENT_CENTER, 20, 10, Color.BLACK)


func _draw_path(cells: Array) -> void:
	if path.is_empty():
		return
	var lookup: Dictionary = {}
	for e: Array in cells:
		lookup[e[1]] = e[2]
	var prev: Variant = null
	for i: int in path.size():
		var p: Variant = lookup.get(path[i])
		if p != null:
			if prev != null and (prev as Vector2).distance_to(p as Vector2) < W * 1.5:
				draw_line(prev as Vector2, p as Vector2, Color(1, 1, 1, 0.6), 2.0)
			draw_circle(p as Vector2, 3.0 if i < path.size() - 1 else 5.0, Color(1, 1, 1, 0.85))
			if i == path.size() - 1 and not path_label.is_empty():
				draw_circle(p as Vector2 + Vector2(8, -8), 7.0, Color.BLACK)
				draw_string(font, p as Vector2 + Vector2(1, -4), path_label, HORIZONTAL_ALIGNMENT_CENTER, 14, 11, Color("#ffd86b"))
		prev = p


## Trade mode: a dashed gold line for every known route (sea routes blue).
func _draw_trade_routes() -> void:
	for r: Dictionary in world.trade_routes:
		var a: City = world.city(int(r["from"]))
		var b: City = world.city(int(r["to"]))
		if a == null or b == null or _vis(a.cell) == Player.VIS_UNKNOWN or _vis(b.cell) == Player.VIS_UNKNOWN:
			continue
		var pa: Vector2 = cell_center(a.cell)
		var pb: Vector2 = pa + (cell_center(b.cell) - pa)
		if map.wrap_x:
			var ww: float = float(map.width) * W
			var d: float = cell_center(b.cell).x - pa.x
			if absf(d) > ww / 2.0:
				pb.x -= signf(d) * ww
		var col: Color = Color("#5ab0ff") if bool(r.get("sea", false)) else Color("#ffd040")
		if int(r["owner"]) != viewer:
			col = col.darkened(0.35)
		draw_dashed_line(pa, pb, Color(0, 0, 0, 0.6), 4.0, 8.0)
		draw_dashed_line(pa, pb, col, 2.0, 8.0)
		draw_circle(pb, 3.5, col)
