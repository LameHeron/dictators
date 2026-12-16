class_name Minimap
extends Control
## Small overview of the whole map: terrain colors, owners, fog and the camera
## frame. Click or drag to move the camera.

signal jump_requested(world_pos: Vector2)

const PAPER: Color = Color("#d6c094")

var renderer: MapRenderer
var camera: Camera2D
var _texture: ImageTexture
var _image: Image


func _ready() -> void:
	custom_minimum_size = Vector2(240, 150)
	mouse_filter = Control.MOUSE_FILTER_STOP


## Rebuilds the minimap image (call after turns or map edits).
func refresh() -> void:
	if renderer == null or renderer.map == null:
		return
	var m: HexMap = renderer.map
	var w: World = renderer.world
	var colors: Dictionary = {}
	for t: Dictionary in renderer.data.all("terrain"):
		colors[t["id"]] = Color.html(str(t.get("color", "#ff00ff")))
	_image = Image.create(m.width * 2 + 1, m.height, false, Image.FORMAT_RGB8)
	_image.fill(PAPER)
	for y: int in m.height:
		for x: int in m.width:
			var c := Vector2i(x, y)
			var col: Color = colors.get(m.terrain_at(c), Color.MAGENTA)
			if w != null:
				var own: int = w.owner_at(c)
				if own >= 0:
					col = col.lerp(w.player(own).color, 0.55)
				var tint: Color = MapOverlay.cell_tint(w, renderer.viewer, c, renderer.overlay)
				if tint.a > 0.0:
					col = col.lerp(Color(tint, 1.0), minf(1.0, tint.a * 1.6))
				if w.city_at(c) != null:
					col = Color.WHITE if own < 0 else w.player(own).color.lightened(0.4)
				if renderer.viewer >= 0:
					var vis: int = w.player(renderer.viewer).visibility[m.index_of(c)]
					# Like the map: unexplored is old paper, fogged is sepia ink on it.
					if vis == Player.VIS_UNKNOWN:
						col = PAPER
					elif vis == Player.VIS_EXPLORED:
						col = PAPER * (0.35 + 0.95 * col.get_luminance())
			var px: int = x * 2 + (y & 1)
			_image.set_pixel(px, y, col)
			_image.set_pixel(px + 1, y, col)
	if _texture == null or _texture.get_size() != Vector2(_image.get_size()):
		_texture = ImageTexture.create_from_image(_image)
	else:
		_texture.update(_image)
	queue_redraw()


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.8))
	if _texture == null or renderer == null or renderer.map == null:
		return
	var r: Rect2 = _map_rect()
	draw_texture_rect(_texture, r, false)
	if camera != null:
		# The part of the world the camera shows, in minimap space. On maps
		# that wrap, the frame continues on the other side.
		# Exactly what the map renderer shows (the same rect it culls with).
		var view: Rect2 = renderer.view_rect()
		var world_size: Vector2 = renderer.world_size()
		var rel_pos: Vector2 = view.position / world_size
		var rel_size: Vector2 = view.size / world_size
		if renderer.map.wrap_x:
			rel_pos.x = fposmod(rel_pos.x, 1.0)
		var frame := Rect2(r.position + rel_pos * r.size, rel_size * r.size)
		var clip := frame.intersection(r)
		draw_rect(clip, Color.WHITE, false, 1.0)
		if renderer.map.wrap_x and frame.end.x > r.end.x:
			var rest := Rect2(Vector2(r.position.x, frame.position.y), Vector2(frame.end.x - r.end.x, frame.size.y)).intersection(r)
			draw_rect(rest, Color.WHITE, false, 1.0)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.5, 0.5, 0.5), false, 1.0)


## Where the map image goes: fitted inside the control with the proportions of
## the real world (hex rows overlap, so the image's own 2:1 pixels are not).
func _map_rect() -> Rect2:
	var world: Vector2 = renderer.world_size()
	var s: float = minf(size.x / world.x, size.y / world.y)
	var draw_size: Vector2 = world * s
	return Rect2((size - draw_size) / 2.0, draw_size)


func _gui_input(event: InputEvent) -> void:
	var b := event as InputEventMouseButton
	var m := event as InputEventMouseMotion
	if (b != null and b.pressed and b.button_index == MOUSE_BUTTON_LEFT) or (m != null and (m.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0):
		if _image == null:
			return
		var r: Rect2 = _map_rect()
		var local: Vector2 = (event as InputEventMouse).position
		var rel: Vector2 = (local - r.position) / r.size
		jump_requested.emit(rel * renderer.world_size())
		accept_event()
