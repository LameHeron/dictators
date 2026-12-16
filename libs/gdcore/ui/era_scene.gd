class_name EraScene
extends Control
## The picture of an era (eras/<id>/scene.png) with its moving parts, as the
## era's `scene_anim` in info.yaml describes them (see assets/objects/eras/README.md).
## Everything is drawn in scene pixels and scaled up, so motion stays on the
## pixel grid like the rest of the art. The picture covers the control; when it
## is cropped, the lower part stays in view (buildings stand there).

## Share of the cropped height cut from the top (1.0 keeps the bottom edge).
@export var crop_bias: float = 0.85

var era_id: String = ""
var texture: Texture2D
var anims: Array = []
var time: float = 0.0
var _sprites: Dictionary = {}    # sprite name -> Texture2D
var _stars: Dictionary = {}      # anim index -> Array of [Vector2, phase, speed]


func setup(era: Dictionary) -> void:
	era_id = str(era.get("id", ""))
	texture = SpriteBank.get_texture("eras", era_id, "scene")
	anims = era.get("scene_anim", [])
	for a: Dictionary in anims:
		var name: String = str(a.get("sprite", ""))
		if not name.is_empty() and not _sprites.has(name):
			_sprites[name] = SpriteBank.get_texture("eras", era_id, "scene_" + name)
	clip_contents = true
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	queue_redraw()


func _process(delta: float) -> void:
	# A still picture when the player turned era animations off.
	if texture != null and is_visible_in_tree() and Prefs.era_animation:
		time += delta
		queue_redraw()


func _draw() -> void:
	if texture == null:
		return
	var ts: Vector2 = texture.get_size()
	var k: float = maxf(size.x / ts.x, size.y / ts.y)
	var off := Vector2((size.x - ts.x * k) / 2.0, (size.y - ts.y * k) * crop_bias)
	draw_set_transform(off, 0.0, Vector2(k, k))
	draw_texture(texture, Vector2.ZERO)
	for i: int in anims.size():
		_draw_anim(i, anims[i] as Dictionary, ts)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_anim(index: int, a: Dictionary, ts: Vector2) -> void:
	var col := Color.html(str(a.get("color", "#ffffff")))
	match str(a.get("kind", "")):
		"move":
			_draw_move(a, ts)
		"lift":
			_draw_lift(a)
		"smoke":
			var at := Vector2(float(a.get("x", 0)), float(a.get("y", 0)))
			_draw_smoke(a, col, func(_t: float) -> Vector2: return at)
		"turbine":
			_draw_turbine(a, col)
		"flag":
			_draw_flag(a, col)
		"twinkle":
			_draw_twinkle(index, a, col)
		"glint":
			_draw_glint(index, a, col)
		"blink":
			var period: float = float(a.get("period", 1.0))
			if fposmod(time, period) < period * 0.45:
				_px(float(a.get("x", 0)), float(a.get("y", 0)), col)
				_px(float(a.get("x", 0)) - 1.0, float(a.get("y", 0)), Color(col, 0.4))
				_px(float(a.get("x", 0)) + 1.0, float(a.get("y", 0)), Color(col, 0.4))


# ---------------------------------------------------------------- kinds

## Left edge of a moving sprite at time t.
func _move_x(a: Dictionary, w: float, ts: Vector2, t: float) -> float:
	var speed: float = float(a.get("speed", 0))
	var r: Array = a.get("range", [-w, ts.x])
	var r0: float = float(r[0])
	var span: float = maxf(1.0, float(r[1]) - r0)
	var travel: float = float(a.get("x", 0)) - r0 + speed * t
	if bool(a.get("pingpong", false)):
		return r0 + pingpong(travel, span)
	return r0 + fposmod(travel, span)


func _draw_move(a: Dictionary, ts: Vector2) -> void:
	var tex: Texture2D = _sprites.get(str(a.get("sprite", "")))
	if tex == null:
		return
	var w: float = tex.get_width()
	var y: float = float(a.get("y", 0))
	var bob: float = float(a.get("bob", 0))
	if bob != 0.0:
		y += roundf(sin(time * 1.7 + float(a.get("x", 0))) * bob)
	var x: float = _move_x(a, w, ts, time)
	if a.has("trail"):
		var tc := Color.html(str(a["trail"]))
		var dir: float = -signf(float(a.get("speed", 1)))
		var start: float = x if dir < 0.0 else x + w
		var ty: float = y + floorf(tex.get_height() * 0.6)
		for i: int in 70:
			_px(start + dir * float(i), ty, Color(tc, 0.85 * (1.0 - float(i) / 70.0)))
	draw_texture(tex, Vector2(roundf(x), roundf(y)))
	if a.has("smoke"):
		var d: Array = a["smoke"]
		# The smoke trails behind the sprite, whichever way it goes.
		var sm: Dictionary = {"size": 3.0, "rise": 18.0, "drift": -8.0 * signf(float(a.get("speed", 1))), "puffs": 7, "period": 2.2}
		var sc := Color.html(str(a.get("smoke_color", "#e0e0e0")))
		var base_y: float = float(a.get("y", 0)) + float(d[1])
		_draw_smoke(sm, sc, func(t: float) -> Vector2: return Vector2(_move_x(a, w, ts, t) + float(d[0]), base_y))


func _draw_lift(a: Dictionary) -> void:
	var tex: Texture2D = _sprites.get(str(a.get("sprite", "")))
	if tex == null:
		return
	var ys: Array = a.get("y", [0, 0])
	var y0: float = float(ys[0])
	var span: float = maxf(1.0, float(ys[1]) - y0)
	var y: float = y0 + pingpong(float(a.get("speed", 1)) * time, span)
	draw_texture(tex, Vector2(roundf(float(a.get("x", 0))), roundf(y)))


## Puffs leave the emitter (where it was when they left), grow, drift and fade.
func _draw_smoke(a: Dictionary, col: Color, origin: Callable) -> void:
	var n: int = int(a.get("puffs", 6))
	var period: float = float(a.get("period", 3.0))
	var rise: float = float(a.get("rise", 22))
	var drift: float = float(a.get("drift", 8))
	var grow: float = float(a.get("size", 4))
	for i: int in n:
		var age: float = fposmod(time + float(i) * period / float(n), period)
		var p: float = age / period
		var cycle: float = floorf((time - age) / period)
		var wobble: float = sin(cycle * 7.13 + float(i) * 2.9) * 1.5
		var at: Vector2 = origin.call(time - age)
		var c := Color(col.lightened(0.25 * p), 0.95 * (1.0 - p * p))
		_disc(at.x + drift * p + wobble * p, at.y - rise * p, 1.0 + grow * p, c)


func _draw_turbine(a: Dictionary, col: Color) -> void:
	var x: float = float(a.get("x", 0))
	var y: float = float(a.get("y", 0))
	var length: int = int(a.get("length", 8))
	var ang: float = time * float(a.get("speed", 1.5))
	for b: int in 3:
		var dir := Vector2.from_angle(ang + TAU * float(b) / 3.0)
		for s: int in range(1, length + 1):
			_px(x + dir.x * float(s), y + dir.y * float(s), col)
	_px(x, y, col.darkened(0.3))


func _draw_flag(a: Dictionary, col: Color) -> void:
	var x: float = float(a.get("x", 0)) + 1.0
	var y: float = float(a.get("y", 0))
	for c: int in 7:
		var lift: float = roundf(sin(time * 5.0 - float(c) * 0.9) * float(c) / 6.0 * 1.2)
		var h: float = 4.0 - floorf(float(c) / 4.0)
		var shade: Color = col if (int(time * 5.0 - float(c) * 0.9) % 2 == 0) else col.darkened(0.2)
		draw_rect(Rect2(x + float(c), y + lift, 1.0, h), shade)


func _draw_twinkle(index: int, a: Dictionary, col: Color) -> void:
	if not _stars.has(index):
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(era_id) + index
		var r: Array = a.get("rect", [0, 0, 1, 1])
		var list: Array = []
		for i: int in int(a.get("count", 10)):
			var at := Vector2(float(r[0]) + floorf(rng.randf() * float(r[2])), float(r[1]) + floorf(rng.randf() * float(r[3])))
			list.append([at, rng.randf() * TAU, rng.randf_range(1.0, 3.0)])
		_stars[index] = list
	for s: Array in _stars[index]:
		var at: Vector2 = s[0]
		var v: float = 0.5 + 0.5 * sin(time * float(s[2]) + float(s[1]))
		_px(at.x, at.y, Color(col, v))
		if v > 0.92:
			for d: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
				_px(at.x + d.x, at.y + d.y, Color(col, 0.5))


## Short glints that come and go at random places in the rect.
func _draw_glint(index: int, a: Dictionary, col: Color) -> void:
	var r: Array = a.get("rect", [0, 0, 1, 1])
	var rng := RandomNumberGenerator.new()
	for i: int in int(a.get("count", 8)):
		var period: float = 1.6 + float(i % 5) * 0.3
		var t: float = time + float(i) * 0.37
		var cycle: int = int(t / period)
		var p: float = fposmod(t, period) / period
		if p > 0.5:
			continue
		rng.seed = hash(era_id) + index * 7919 + i * 104729 + cycle
		var x: float = float(r[0]) + floorf(rng.randf() * float(r[2]))
		var y: float = float(r[1]) + floorf(rng.randf() * float(r[3]))
		var w: float = 1.0 + floorf(sin(p * PI * 2.0) * 3.0)
		draw_rect(Rect2(x - floorf(w / 2.0), y, w, 1.0), Color(col, 0.9))


# ---------------------------------------------------------------- pixels

func _px(x: float, y: float, c: Color) -> void:
	draw_rect(Rect2(floorf(x), floorf(y), 1.0, 1.0), c)


## A filled disc made of whole pixel rows.
func _disc(cx: float, cy: float, r: float, c: Color) -> void:
	var cy0: float = floorf(cy)
	var ri: int = int(ceilf(r))
	for dy: int in range(-ri, ri + 1):
		var h: float = float(dy) + 0.5
		if h * h > r * r:
			continue
		var half: float = sqrt(r * r - h * h)
		var x0: float = roundf(cx - half)
		var x1: float = roundf(cx + half)
		if x1 > x0:
			draw_rect(Rect2(x0, cy0 + float(dy), x1 - x0, 1.0), c)
