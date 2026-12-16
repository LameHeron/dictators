class_name MapOverlay
extends RefCounted
## Map display modes shared by the map and the minimap. Each mode tints cells
## with a color whose alpha is the tint strength; Color(0, 0, 0, 0) leaves the
## cell as it is.

const NONE: String = ""
const MODES: Array[String] = ["", "resources", "trade", "religion", "support", "climate"]
const DIM: Color = Color(0.0, 0.0, 0.04, 0.5)
## What the climate mode shows.
const CLIMATE_VIEWS: Array[String] = ["temperature", "humidity", "soil", "fertility"]
static var climate_view: String = "temperature"
const CLEAR: Color = Color(0, 0, 0, 0)


## Green when loyal, yellow when wavering, red in unrest.
static func support_color(world: World, value: int) -> Color:
	var unrest: int = world.data.rule_int("support.unrest_below", 30)
	var wavering: int = world.data.rule_int("support.wavering_below", 60)
	if value < unrest:
		return Color("#e04a3a")
	if value < wavering:
		return Color("#e8c23a")
	return Color("#5cc85a")


static func religion_color(world: World, rel_id: String) -> Color:
	if rel_id.is_empty() or not world.religions.has(rel_id):
		return CLEAR
	var founder: int = int(world.religions[rel_id].get("founder", -1))
	if founder < 0:
		return Color.WHITE
	return world.player(founder).color.lightened(0.15)


## The city whose territory holds the cell.
static func city_of(world: World, cell: Vector2i) -> City:
	return world.city(world.tile_city_id(cell)) if world.tile_city_id(cell) >= 0 else null


static func trade_of(world: World, viewer: int, cell: Vector2i) -> int:
	var p: Player = world.player(viewer) if viewer >= 0 else null
	return int(Economy.tile_yields(world, cell, p, []).get("trade", 0))


static func cell_tint(world: World, viewer: int, cell: Vector2i, mode: String) -> Color:
	if world == null or mode.is_empty():
		return CLEAR
	match mode:
		"resources":
			if not Deposits.visible_resource(world, viewer, cell).is_empty():
				return Color(1.0, 0.85, 0.3, 0.18)
			if viewer >= 0 and world.player(viewer).surveyed.has(cell):
				# Darker the deeper the land was surveyed (workers: shallow, geologists: very deep).
				var sd: int = int(world.player(viewer).surveyed[cell])
				return Color(0.1, 0.1, 0.16, 0.2 + 0.1 * float(clampi(sd, 0, 3)))
			return DIM
		"trade":
			if world.owner_at(cell) < 0:
				return DIM
			var t: int = trade_of(world, viewer, cell)
			if t <= 0:
				return DIM
			return Color(1.0, 0.8, 0.15, clampf(0.15 + 0.13 * float(t), 0.0, 0.65))
		"religion":
			var c: City = city_of(world, cell)
			if c == null or c.religion.is_empty():
				return DIM
			return Color(religion_color(world, c.religion), 0.5)
		"support":
			# Populated tiles show their own loyalty, the rest their city's support.
			if world.tile_loyalty.has(cell):
				return Color(support_color(world, int(world.tile_loyalty[cell])), 0.55)
			var c2: City = city_of(world, cell)
			if c2 == null:
				return DIM
			return Color(support_color(world, c2.support), 0.3)
		"climate":
			return climate_tint(world, cell)
	return CLEAR


static func climate_tint(world: World, cell: Vector2i) -> Color:
	var m: HexMap = world.map
	match climate_view:
		"humidity":
			return Color(Climate.humidity_color(Climate.humidity(world, cell)), 0.6)
		"soil":
			if not m.has_soils():
				return DIM
			var s: String = m.soil[m.index_of(m.wrap_cell(cell))]
			if s.is_empty():
				return DIM
			return Color(Color.html(str(world.data.find("soils", s).get("color", "#808080"))).lightened(0.2), 0.65)
		"fertility":
			if not m.has_soils() or m.soil[m.index_of(m.wrap_cell(cell))].is_empty():
				return DIM
			var f: float = m.fertility[m.index_of(m.wrap_cell(cell))]
			return Color(Color("#a05a2a").lerp(Color("#3ad040"), clampf(f / 100.0, 0.0, 1.0)), 0.6)
	return Color(Climate.temp_color(Climate.temperature(world, cell)), 0.6)
