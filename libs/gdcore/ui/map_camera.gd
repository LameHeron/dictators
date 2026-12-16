class_name MapCamera
extends Camera2D
## Camera for hex maps: arrow/WASD panning, mouse wheel and pinch zoom, middle
## mouse drag and trackpad panning. Wraps horizontally on maps that wrap.
## Zoom is kept as pixel_zoom: physical screen pixels per art pixel. The camera
## divides it by the interface scale (UiScale), so the map keeps its size when the
## interface is scaled, and wheel steps land on whole numbers for crisp pixel art.

const PAN_SPEED: float = 700.0
const MIN_PIXEL_ZOOM: float = 0.5
const MAX_PIXEL_ZOOM: float = 8.0
## Default pixel zoom at 100% interface scale; it follows the interface scale in
## whole steps (2 on a normal screen, 4 on Retina or a large monitor).
const DEFAULT_PIXEL_ZOOM: float = 2.0

var renderer: MapRenderer
var keyboard_pan: bool = true
var use_wasd: bool = true
var pixel_zoom: float = 2.0
var _dragging: bool = false


func _ready() -> void:
	pixel_zoom = DEFAULT_PIXEL_ZOOM * maxf(1.0, roundf(UiScale.scale))
	UiScale.scale_changed.connect(func(_s: float) -> void: _apply_zoom())
	_apply_zoom()


func set_pixel_zoom(z: float) -> void:
	pixel_zoom = clampf(z, MIN_PIXEL_ZOOM, MAX_PIXEL_ZOOM)
	_apply_zoom()


func _apply_zoom() -> void:
	var z: float = pixel_zoom / maxf(UiScale.scale, 0.01)
	zoom = Vector2(z, z)


func center_on(p: Vector2) -> void:
	position = p
	_clamp()


func center_on_cell(cell: Vector2i) -> void:
	if renderer != null:
		center_on(renderer.cell_center(cell))


func _process(delta: float) -> void:
	if not keyboard_pan or get_viewport().gui_get_focus_owner() is LineEdit:
		return
	var dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_LEFT) or (use_wasd and Input.is_key_pressed(KEY_A)):
		dir.x -= 1
	if Input.is_key_pressed(KEY_RIGHT) or (use_wasd and Input.is_key_pressed(KEY_D)):
		dir.x += 1
	if Input.is_key_pressed(KEY_UP) or (use_wasd and Input.is_key_pressed(KEY_W)):
		dir.y -= 1
	if Input.is_key_pressed(KEY_DOWN) or (use_wasd and Input.is_key_pressed(KEY_S)):
		dir.y += 1
	if dir != Vector2.ZERO:
		position += dir.normalized() * PAN_SPEED * delta / zoom.x
		_clamp()


func _unhandled_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button != null:
		if button.button_index == MOUSE_BUTTON_MIDDLE:
			_dragging = button.pressed
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_step_zoom(1)
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_step_zoom(-1)
	var motion := event as InputEventMouseMotion
	if motion != null and _dragging:
		position -= motion.relative / zoom.x
		_clamp()
	var pan := event as InputEventPanGesture
	if pan != null:
		position += pan.delta * 12.0 / zoom.x
		_clamp()
	var mag := event as InputEventMagnifyGesture
	if mag != null:
		_zoom_at(mag.factor)


## Mouse wheel: whole-number pixel zoom (quarters below 1 for an overview).
func _step_zoom(dir: int) -> void:
	var z: float = pixel_zoom
	if dir > 0:
		z = floorf(z * 4.0 + 1.0) / 4.0 if z < 1.0 else floorf(z) + 1.0
	else:
		z = ceilf(z) - 1.0 if z > 1.0 else ceilf(z * 4.0 - 1.0) / 4.0
	set_pixel_zoom(z)


## Pinch: free zoom.
func _zoom_at(factor: float) -> void:
	set_pixel_zoom(pixel_zoom * factor)


func _clamp() -> void:
	if renderer == null or renderer.map == null:
		return
	var size: Vector2 = renderer.world_size()
	if renderer.map.wrap_x:
		position.x = fposmod(position.x, renderer.world_width())
	else:
		position.x = clampf(position.x, 0.0, size.x)
	position.y = clampf(position.y, 0.0, size.y)
