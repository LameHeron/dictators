class_name TileArt
extends RefCounted
## Procedural pixel-art placeholders for hex terrain, in the spirit of early-90s
## DOS strategy games. Each terrain gets a few variants built from its pattern and
## base color in the terrain's info.yaml. sprite.png in the terrain's folder
## assets/objects/terrain/<id>/ (TILE_W x TILE_H, transparent outside the hex)
## replaces the generated art; extra variants are sprite_1.png, sprite_2.png, ...

const TILE_W: int = 28
const TILE_H: int = 32
const ROW_STEP: int = 24
const VARIANTS: int = 4

var textures: Dictionary = {}   # terrain id -> Array[Texture2D]
var grounds: Dictionary = {}    # flat terrain id -> seamless ground Texture2D (ground.png)
var any_grounds: Dictionary = {} # every terrain with a ground.png (coast fills under sprites)
var features: Dictionary = {}    # terrain id -> {kind, density, count, sprites: Array[Texture2D]}
var mask: Image


func _init() -> void:
	mask = hex_mask()


## A TILE_W x TILE_H image with opaque pixels inside the pointy-top hex.
static func hex_mask() -> Image:
	var img := Image.create(TILE_W, TILE_H, false, Image.FORMAT_RGBA8)
	for y: int in TILE_H:
		for x: int in TILE_W:
			if inside(float(x) + 0.5, float(y) + 0.5):
				img.set_pixel(x, y, Color.WHITE)
			else:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
	return img


static func inside(px: float, py: float) -> bool:
	var cx: float = float(TILE_W) / 2.0
	var dx: float = absf(px - cx)
	var dy: float = absf(py - float(TILE_H) / 2.0)
	if dx > cx:
		return false
	# Slanted edges: from (cx, H/4) to (0, H/2) relative to the center.
	return dy <= float(TILE_H) / 2.0 - dx * (float(TILE_H) / 4.0) / cx


func build(data: GameData) -> void:
	textures.clear()
	grounds.clear()
	features.clear()
	any_grounds.clear()
	for t: Dictionary in data.all("terrain"):
		var id: String = t["id"]
		var gpath: String = str((t.get("sprites", {}) as Dictionary).get("ground", ""))
		if not gpath.is_empty() and ResourceLoader.exists(gpath):
			any_grounds[id] = load(gpath) as Texture2D
			if bool(t.get("flat", false)) or t.has("features"):
				grounds[id] = any_grounds[id]
		var feat: Dictionary = t.get("features", {})
		var flist: Array[Texture2D] = []
		for i: int in int(feat.get("sprites", 0)):
			var fpath: String = str((t.get("sprites", {}) as Dictionary).get("feature_%d" % i, ""))
			if not fpath.is_empty() and ResourceLoader.exists(fpath):
				flist.append(load(fpath) as Texture2D)
		if not flist.is_empty():
			features[id] = {"kind": str(feat.get("kind", "")), "density": float(feat.get("density", 0.8)), "count": int(feat.get("count", 3)), "sprites": flist}
		var list: Array[Texture2D] = []
		var sprites: Dictionary = t.get("sprites", {})
		var path: String = str(sprites.get("sprite", ""))
		if not path.is_empty() and ResourceLoader.exists(path):
			list.append(load(path) as Texture2D)
			for v: int in range(1, 16):
				var vpath: String = str(sprites.get("sprite_%d" % v, ""))
				if vpath.is_empty() or not ResourceLoader.exists(vpath):
					break
				list.append(load(vpath) as Texture2D)
		else:
			var base := Color.html(str(t.get("color", "#ff00ff")))
			for v: int in VARIANTS:
				list.append(ImageTexture.create_from_image(_paint(str(t.get("pattern", "grass")), base, hash(id) + v * 7919)))
		textures[id] = list


## Seamless ground for a flat terrain, or null (draw the tile sprite instead).
func ground(terrain_id: String) -> Texture2D:
	return grounds.get(terrain_id, null)


## The terrain's ground texture even when it is drawn with a sprite.
func ground_any(terrain_id: String) -> Texture2D:
	return any_grounds.get(terrain_id, null)


func texture(terrain_id: String, cell: Vector2i) -> Texture2D:
	var list: Array = textures.get(terrain_id, [])
	if list.is_empty():
		return null
	return list[absi(cell.x * 73856093 ^ cell.y * 19349663) % list.size()]


func _paint(pattern: String, base: Color, seed_: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var img := Image.create(TILE_W, TILE_H, false, Image.FORMAT_RGBA8)
	img.fill(base)
	var dark: Color = base.darkened(0.25)
	var light: Color = base.lightened(0.18)
	match pattern:
		"water":
			for i: int in 7:
				var x: int = rng.randi_range(2, TILE_W - 8)
				var y: int = rng.randi_range(4, TILE_H - 5)
				for k: int in rng.randi_range(3, 5):
					img.set_pixel(x + k, y + (1 if k % 2 == 0 else 0), light)
		"grass":
			_speckle(img, rng, dark, 26)
			_speckle(img, rng, light, 18)
		"sand":
			_speckle(img, rng, dark, 14)
			for i2: int in 3:
				var y2: int = rng.randi_range(6, TILE_H - 7)
				for x2: int in range(rng.randi_range(3, 8), rng.randi_range(14, TILE_W - 3)):
					img.set_pixel(x2, y2, light)
		"ice":
			_speckle(img, rng, Color(0.75, 0.85, 0.95), 16)
			for i3: int in 2:
				var x3: int = rng.randi_range(5, TILE_W - 6)
				var y3: int = rng.randi_range(6, TILE_H - 8)
				for k3: int in 6:
					img.set_pixel(clampi(x3 + k3 - rng.randi_range(0, 1), 0, TILE_W - 1), y3 + k3 / 2, Color(0.6, 0.72, 0.86))
		"forest":
			_speckle(img, rng, base.lightened(0.1), 12)
			for i4: int in 6:
				_tree(img, rng.randi_range(5, TILE_W - 6), rng.randi_range(9, TILE_H - 6), base.darkened(0.45), base.lightened(0.15))
		"swamp":
			_speckle(img, rng, dark, 18)
			for i5: int in 4:
				var x5: int = rng.randi_range(5, TILE_W - 9)
				var y5: int = rng.randi_range(7, TILE_H - 8)
				for k5: int in 4:
					img.set_pixel(x5 + k5, y5, Color(0.25, 0.4, 0.55))
				img.set_pixel(x5 + 1, y5 - 2, base.lightened(0.3))
				img.set_pixel(x5 + 1, y5 - 1, base.lightened(0.3))
		"hills":
			_speckle(img, rng, dark, 10)
			for i6: int in 2:
				_bump(img, 6 + i6 * 11, 14 + i6 * 6, 7, light, dark)
		"mountains":
			_speckle(img, rng, dark, 10)
			_peak(img, 9, 22, 8, base.darkened(0.35), light)
			_peak(img, 18, 20, 9, base.darkened(0.3), light)
	# Hex mask with a darker rim.
	for y: int in TILE_H:
		for x: int in TILE_W:
			if mask.get_pixel(x, y).a < 0.5:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
			elif not TileArt.inside(float(x) + 1.5, float(y) + 0.5) or not TileArt.inside(float(x) - 0.5, float(y) + 0.5) or not TileArt.inside(float(x) + 0.5, float(y) + 1.6) or not TileArt.inside(float(x) + 0.5, float(y) - 0.6):
				img.set_pixel(x, y, img.get_pixel(x, y).darkened(0.18))
	return img


func _speckle(img: Image, rng: RandomNumberGenerator, c: Color, count: int) -> void:
	for i: int in count:
		img.set_pixel(rng.randi_range(0, TILE_W - 1), rng.randi_range(0, TILE_H - 1), c)


func _tree(img: Image, x: int, y: int, c: Color, hl: Color) -> void:
	for dy: int in 4:
		for dx: int in range(-dy / 2 - 1, dy / 2 + 2):
			_px(img, x + dx, y - 4 + dy, c)
	_px(img, x - 1, y - 3, hl)
	_px(img, x, y, Color(0.3, 0.2, 0.1))


func _bump(img: Image, x: int, y: int, r: int, light: Color, dark: Color) -> void:
	for dx: int in range(-r, r + 1):
		var h: int = int(sqrt(float(r * r - dx * dx)) * 0.6)
		for dy: int in h:
			_px(img, x + dx, y - dy, light if dx < 0 else dark)


func _peak(img: Image, x: int, y: int, h: int, dark: Color, light: Color) -> void:
	for dy: int in h:
		for dx: int in range(-dy, dy + 1):
			var c: Color = light if dx < 0 else dark
			if dy < 3:
				c = Color(0.95, 0.95, 0.98)
			_px(img, x + dx, y - h + dy, c)


func _px(img: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < TILE_W and y < TILE_H:
		img.set_pixel(x, y, c)
