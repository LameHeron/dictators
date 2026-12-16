extends SceneTree
## Map generator statistics: lakes, oases, deltas, streams. Usage:
## godot --headless --path apps/desktop -s res://addons/gdcore/tests/genstats.gd -- <preset> <seed>


func _init() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var preset_id: String = args[0] if args.size() > 0 else "continents"
	var seed_: int = int(args[1]) if args.size() > 1 else 1
	var data: GameData = TestHelpers.data()
	var path: String = "res://assets/build/generators/%s.json" % preset_id
	var preset: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path)) as Dictionary
	var m: HexMap = MapGenerator.generate(data, preset, seed_)
	var counts: Dictionary = {}
	for t: String in m.terrain:
		counts[t] = int(counts.get(t, 0)) + 1
	var streams := 0
	var mouths := 0
	for c: Vector2i in m.rivers:
		if m.river_size(c) <= 2:
			streams += 1
		if m.mouth_water(c).x >= 0:
			mouths += 1
	print("lakes %d, oases %d, deserts %d, river cells %d, small (stream) cells %d, mouths %d, deltas %d" % [
		int(counts.get("lake", 0)), int(counts.get("oasis", 0)), int(counts.get("desert", 0)), m.rivers.size(), streams, mouths, m.deltas.size()])
	quit(0)
