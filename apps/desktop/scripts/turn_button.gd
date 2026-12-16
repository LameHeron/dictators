class_name TurnButton
extends Control
## The big round button in the bottom-right corner. While something still
## needs the player (a unit with moves, a city without production, research
## to pick) it shows that and jumps to it; when everything is done it becomes
## the hourglass that ends the turn. A banner above names the action.

signal activated

enum State { END_TURN, UNIT, CITY, RESEARCH, BUSY }

const ICONS: Dictionary = {
	State.END_TURN: "res://assets/ui/icons/turn_hourglass.png",
	State.UNIT: "res://assets/ui/icons/turn_unit.png",
	State.CITY: "res://assets/ui/icons/turn_city.png",
	State.RESEARCH: "res://assets/ui/icons/turn_tech.png",
	State.BUSY: "res://assets/ui/icons/turn_hourglass.png",
}

const BRONZE: Color = Color("#b8893a")
const BRONZE_LIGHT: Color = Color("#f0cc78")
const BRONZE_DARK: Color = Color("#5c3c14")
const RIM: Color = Color("#1a120a")
const FACE_END: Color = Color("#2f6c3c")      # green: ready to end the turn
const FACE_TODO: Color = Color("#24417a")     # blue: something to do first
const FACE_BUSY: Color = Color("#3a3a44")

var state: int = State.END_TURN
var label_text: String = ""
var count: int = 0             # how many things wait (shown on a badge)
var radius: float = 46.0
var _hover: bool = false
var _pressed: bool = false
var _time: float = 0.0
var _icons: Dictionary = {}
var _font: Font


func _ready() -> void:
	_font = ThemeDB.fallback_font
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_entered.connect(func() -> void:
		_hover = true
		queue_redraw())
	mouse_exited.connect(func() -> void:
		_hover = false
		_pressed = false
		queue_redraw())
	for k: int in ICONS:
		_icons[k] = load(ICONS[k]) as Texture2D
	_fit()


func set_state(s: int, text: String, waiting: int = 0) -> void:
	if s == state and text == label_text and waiting == count:
		return
	state = s
	label_text = text
	count = waiting
	tooltip_text = text
	_fit()


func set_radius(r: float) -> void:
	radius = r
	_fit()


func _fit() -> void:
	# Room for the dial and, above it, the banner (right-aligned with the dial).
	var bw: float = _banner_width() if _font != null else 0.0
	custom_minimum_size = Vector2(maxf(radius * 2.0 + 8.0, bw + 6.0), radius * 2.0 + _font_size() + 24.0)
	queue_redraw()


func _font_size() -> int:
	return int(maxf(13.0, radius * 0.24))


func _banner_width() -> float:
	return _font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size()).x + 28.0


func _process(delta: float) -> void:
	_time += delta
	if state == State.END_TURN or state == State.BUSY:
		queue_redraw()   # pulse and turning dial


func _gui_input(event: InputEvent) -> void:
	var b := event as InputEventMouseButton
	if b == null or b.button_index != MOUSE_BUTTON_LEFT:
		return
	if not _inside(b.position):
		return
	if b.pressed:
		_pressed = true
		queue_redraw()
	elif _pressed:
		_pressed = false
		queue_redraw()
		if state != State.BUSY:
			activated.emit()
	accept_event()


func _has_point(point: Vector2) -> bool:
	return _inside(point) or _banner_rect().has_point(point)


func _inside(p: Vector2) -> bool:
	return p.distance_to(_center()) <= radius + 4.0


func _center() -> Vector2:
	return Vector2(size.x - radius - 4.0, size.y - radius - 4.0)


func _banner_rect() -> Rect2:
	var fs: int = _font_size()
	var w: float = _banner_width()
	var c: Vector2 = _center()
	# Centered over the dial, but never past the right edge of the control.
	var x: float = minf(c.x - w / 2.0, size.x - w - 3.0)
	return Rect2(Vector2(x, c.y - radius - fs - 18.0), Vector2(w, fs + 10.0))


func _draw() -> void:
	var c: Vector2 = _center()
	var r: float = radius
	var press: float = 1.5 if _pressed else 0.0
	c += Vector2(0, press)
	# Drop shadow, dark rim and the bronze ring with light from the top left.
	draw_circle(c + Vector2(2, 4), r + 3.0, Color(0, 0, 0, 0.45))
	draw_circle(c, r + 3.0, RIM)
	draw_circle(c, r, BRONZE_DARK)
	draw_arc(c, r - 3.0, PI * 0.75, PI * 1.75, 48, BRONZE_LIGHT, 5.0)
	draw_arc(c, r - 3.0, PI * 1.75, PI * 2.75, 48, BRONZE, 5.0)
	# Notches around the ring; they turn while the other players move.
	var spin: float = _time * 1.5 if state == State.BUSY else 0.0
	for i: int in 12:
		var a: float = spin + float(i) * TAU / 12.0
		var dir := Vector2(cos(a), sin(a))
		draw_line(c + dir * (r - 7.5), c + dir * (r - 1.0), BRONZE_DARK if i % 3 else RIM, 2.0 if i % 3 else 3.0)
	# Inner face.
	var face: Color = FACE_END if state == State.END_TURN else (FACE_BUSY if state == State.BUSY else FACE_TODO)
	if _hover and state != State.BUSY:
		face = face.lightened(0.15)
	var inner: float = r * 0.76
	draw_circle(c, inner + 2.0, RIM)
	draw_circle(c, inner, face.darkened(0.25))
	draw_circle(c + Vector2(0, -inner * 0.12), inner * 0.9, face)
	draw_circle(c + Vector2(-inner * 0.3, -inner * 0.38), inner * 0.32, Color(1, 1, 1, 0.08))
	# Pulse when the turn can end.
	if state == State.END_TURN:
		var pulse: float = 0.5 + 0.5 * sin(_time * 3.0)
		draw_arc(c, inner + 1.0, 0.0, TAU, 64, Color(BRONZE_LIGHT, 0.25 + 0.45 * pulse), 2.0)
	# Icon at a whole number of pixels per art pixel.
	var tex: Texture2D = _icons.get(state)
	if tex != null:
		var k: float = maxf(1.0, floorf(inner * 1.7 / tex.get_size().x))
		var ts: Vector2 = tex.get_size() * k
		var tilt: float = 0.0
		if state == State.BUSY:
			tilt = fmod(_time, 2.0) * PI
		draw_set_transform(c, tilt, Vector2.ONE)
		draw_texture_rect(tex, Rect2(-ts / 2.0, ts), false)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# Badge with the number of things that still wait.
	if count > 0:
		var bc: Vector2 = c + Vector2(r * 0.68, -r * 0.68)
		var bs: int = int(maxf(11.0, r * 0.24))
		draw_circle(bc, r * 0.22 + 2.0, RIM)
		draw_circle(bc, r * 0.22, Color("#c23a2a"))
		draw_string(_font, bc + Vector2(-r * 0.22, bs * 0.36), str(count), HORIZONTAL_ALIGNMENT_CENTER, r * 0.44, bs, Color.WHITE)
	# Banner with the action's name.
	if not label_text.is_empty():
		var br: Rect2 = _banner_rect()
		br.position.y += press
		var fs: int = _font_size()
		draw_rect(br.grow(2.0), RIM)
		draw_rect(br, Color("#1d2440"))
		draw_rect(Rect2(br.position, Vector2(br.size.x, 2.0)), BRONZE)
		draw_rect(Rect2(br.position + Vector2(0, br.size.y - 2.0), Vector2(br.size.x, 2.0)), BRONZE_DARK)
		for side: float in [br.position.x + 5.0, br.end.x - 5.0]:
			draw_circle(Vector2(side, br.get_center().y), 2.0, BRONZE_LIGHT)
		draw_string(_font, Vector2(br.position.x, br.position.y + fs + 2.0), label_text, HORIZONTAL_ALIGNMENT_CENTER, br.size.x, fs, Color("#f3e6c4"))
