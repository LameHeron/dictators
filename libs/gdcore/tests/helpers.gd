class_name TestHelpers
extends RefCounted
## Shared fixtures for tests: real game data and small worlds.

const DATA_PATH: String = "res://assets/build/data.json"
const TINY_MAP: String = "res://assets/build/maps/tests/tiny.json"

static var _data: GameData = null


static func data() -> GameData:
	if _data == null:
		_data = GameData.from_file(DATA_PATH)
	return _data


## A world on a flat grassland map with two players (0 human, 1 AI) and no units.
static func flat_world(w: int = 20, h: int = 14) -> World:
	var m := HexMap.filled(w, h, "grassland")
	var world := World.new()
	var civs: Array[String] = ["romans", "greeks"]
	var humans: Array[bool] = [true, false]
	m.starts = [{"x": 2, "y": 2}, {"x": w - 3, "y": h - 3}]
	world.setup(data(), m, civs, humans, 42)
	for uid: int in world.units.keys():
		world.remove_unit(uid)
	# Neutral fertility so yields are the plain terrain numbers.
	world.map.fertility.fill(50.0)
	return world


## Puts a surface resource on a free tile of the city and lets its owner see it.
static func give_resource(world: World, c: City, rid: String) -> Vector2i:
	for cell: Vector2i in world.map.cells_in_radius(c.cell, 1):
		if cell != c.cell and world.owner_at(cell) == c.owner and world.map.resource_at(cell).is_empty():
			world.map.set_resource(cell, rid)
			world.map.deposits[cell] = {"depth": 0, "amount": -1}
			world.player(c.owner).discovered[cell] = true
			return cell
	return Vector2i(-1, -1)


## Lets the city's owner hold a resource: a surface deposit, or for a
## manufactured one the buildings of its whole chain in this city (core/industry.gd).
static func give_made(world: World, c: City, rid: String) -> void:
	if not Industry.is_manufactured(world, rid):
		var tech: String = str(world.data.find("resources", rid).get("requires_tech", ""))
		if not tech.is_empty():
			world.player(c.owner).techs[tech] = true
		give_resource(world, c, rid)
		return
	var bd: Dictionary = Industry.producers(world, rid)[0]
	for inp: String in Industry.inputs(bd):
		give_made(world, c, inp)
	if not c.has_building(str(bd["id"])):
		c.buildings.append(str(bd["id"]))
