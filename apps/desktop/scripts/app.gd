extends Node
## Root of the game: switches between the main menu, the new game screen and the
## game itself, and owns the current World.

const SAVE_DIR: String = "user://saves"
const AUTOSAVE: String = "user://saves/autosave.json"

var ui_theme: Theme
var world: World = null
var net: NetPlay = null            # the network game being played (see NetPlay)
var _screen: Node = null


func _ready() -> void:
	ui_theme = UiKit.make_theme()
	Prefs.ensure_loaded()
	Prefs.apply_display()
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	NetGame.app_version = str(ProjectSettings.get_setting("application/config/version", ""))
	var args: Dictionary = _user_args()
	# --lang=en: language for this run only (not saved), e.g. for screenshots.
	if args.has("lang"):
		Data.language = str(args["lang"])
	# --mcp / --mcp-http=PORT: no window and no sound, an AI friend's seat served
	# over MCP (see libs/gdcore/mcp and docs/mcp.md).
	if args.has("mcp") or args.has("mcp-http"):
		start_mcp(args)
		return
	Sfx.enabled = Data.sound_enabled
	Sfx.set_library(Data.sounds)
	Data.reloaded.connect(func() -> void: Sfx.set_library(Data.sounds))
	if args.has("smoke"):
		show_main_menu()
		var tour := SmokeTour.new()
		tour.app = self
		tour.out_dir = str(args["smoke"])
		tour.extra_turns = int(args.get("smoke-turns", "0"))
		tour.map_ref = str(args.get("smoke-map", ""))
		add_child(tour)
		tour.run()
		return
	if args.has("smoke-net"):
		var ns := NetSmoke.new()
		ns.app = self
		ns.out_dir = str(args["smoke-net"])
		add_child(ns)
		ns.run()
		return
	if args.has("map"):
		var setup: Dictionary = {"map": "scenario:" + str(args["map"]), "civ": "", "rivals": 2, "seed": randi() % 100000}
		start_new_game(setup)
	elif args.has("load"):
		load_game(str(args["load"]))
	elif args.has("join"):
		show_multiplayer(str(args["join"]))
	else:
		show_main_menu()


func _user_args() -> Dictionary:
	var out: Dictionary = {}
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv: PackedStringArray = a.substr(2).split("=", true, 1)
			out[kv[0]] = kv[1]
		elif a.begins_with("--"):
			out[a.substr(2)] = ""
	return out


## Serves an AI friend's seat over MCP instead of showing the game.
func start_mcp(args: Dictionary) -> void:
	var f := McpFriend.new()
	f.name = "McpFriend"
	f.data = Data.data
	f.version = NetGame.app_version
	f.configure(args)
	Sfx.enabled = false
	add_child(f)


func _set_screen(node: Node) -> void:
	if _screen != null:
		remove_child(_screen)
		_screen.queue_free()
	_screen = node
	add_child(node)


func _wrap_control(c: Control) -> CanvasLayer:
	var layer := CanvasLayer.new()
	c.theme = ui_theme
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(c)
	return layer


func show_main_menu() -> void:
	_end_net()
	world = null
	var menu := MainMenu.new()
	menu.app = self
	_set_screen(_wrap_control(menu))


func show_new_game() -> void:
	_end_net()
	var ng := NewGameScreen.new()
	ng.app = self
	_set_screen(_wrap_control(ng))


## The new game screen for a network game: `on_start` gets the setup.
func show_new_game_for(on_start: Callable) -> void:
	var ng := NewGameScreen.new()
	ng.app = self
	ng.on_start = on_start
	_set_screen(_wrap_control(ng))


func show_multiplayer(join_link: String = "") -> MultiplayerScreen:
	_end_net()
	var mp := MultiplayerScreen.new()
	mp.app = self
	mp.join_link = join_link
	_set_screen(_wrap_control(mp))
	return mp


## Plays a network game from its last accepted turn (session: direct play).
func start_net_game(g: NetGame, session: NetSession = null) -> void:
	_end_net()
	net = NetPlay.new()
	net.name = "NetPlay"
	net.app = self
	net.game = g
	net.session = session
	add_child(net)
	net.adopt()


## A turn file or mail text opened outside the multiplayer screen.
func open_turn_bytes(bytes: PackedByteArray) -> void:
	show_multiplayer().open_bytes.call_deferred(bytes)


func _end_net() -> void:
	if net != null and is_instance_valid(net):
		net.queue_free()
	net = null
	# Lobbies that never became a game.
	for c: Node in get_children():
		if c is NetSession and (c as NetSession).game == null:
			(c as NetSession).close()
			c.queue_free()


## setup: { map: "generator:<id>" | "scenario:<rel path>", size: Vector2i, seed, civ, rivals }
func start_new_game(setup: Dictionary) -> void:
	_end_net()
	world = make_world(setup)
	_show_game()
	world.start_game()


## The world for a new game. setup as for start_new_game; with `seats` (civ ids
## of the human players of a network game, in turn order) every seat is human.
func make_world(setup: Dictionary) -> World:
	var data: GameData = Data.data
	var seed_: int = int(setup.get("seed", 1))
	var m: HexMap = null
	var map_ref: String = str(setup.get("map", "generator:continents"))
	if map_ref.begins_with("scenario:"):
		var rel: String = map_ref.substr(9)
		if not rel.ends_with(".json"):
			rel = rel.get_basename() + ".json"
		m = HexMap.from_file(Data.map_path(rel))
	if m == null:
		var gen_id: String = map_ref.substr(10) if map_ref.begins_with("generator:") else "continents"
		var preset: Dictionary = Data.load_generator(gen_id)
		var size: Vector2i = setup.get("size", Vector2i(0, 0))
		m = MapGenerator.generate(data, preset, seed_, size.x, size.y)
	var civ_ids: PackedStringArray = []
	for cd: Dictionary in data.all("civilizations"):
		if bool(cd.get("playable", true)):
			civ_ids.append(str(cd["id"]))
	var human_civ: String = str(setup.get("civ", ""))
	if human_civ.is_empty() or not civ_ids.has(human_civ):
		human_civ = civ_ids[0]
		for s: Dictionary in m.starts:
			if s.has("civ"):
				human_civ = str(s["civ"])
				break
	var civs: Array[String] = [human_civ]
	var humans: Array[bool] = [true]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var pool: Array[String] = []
	for s2: Dictionary in m.starts:
		if s2.has("civ") and str(s2["civ"]) != human_civ and not pool.has(str(s2["civ"])):
			pool.append(str(s2["civ"]))
	# Rivals with a place on the map come first, in a seeded random order (the Earth
	# map has a historical start for every civilization).
	for i0: int in range(pool.size() - 1, 0, -1):
		var j0: int = rng.randi_range(0, i0)
		var t0: String = pool[i0]
		pool[i0] = pool[j0]
		pool[j0] = t0
	var others: Array = Array(civ_ids)
	others.shuffle()
	for c: String in others:
		if c != human_civ and not pool.has(c):
			pool.append(c)
	# Network game: every seat is a human; seats without a civilization get the
	# next one from the pool.
	var seats: Array = setup.get("seats", []) as Array
	if not seats.is_empty():
		civs.clear()
		humans.clear()
		pool.push_front(human_civ)
		for sc: Variant in seats:
			var want: String = str(sc)
			if want.is_empty() or civs.has(want) or not civ_ids.has(want):
				for pc: String in pool:
					if not civs.has(pc):
						want = pc
						break
			civs.append(want)
			humans.append(true)
	var free_pool: Array[String] = []
	for pc2: String in pool:
		if not civs.has(pc2):
			free_pool.append(pc2)
	pool = free_pool
	for i: int in mini(int(setup.get("rivals", 3)), pool.size()):
		civs.append(pool[i])
		humans.append(false)
	var w := World.new()
	w.settings = {"abundance": str(setup.get("abundance", "normal")), "concealment": str(setup.get("concealment", "normal")),
		"speed": str(setup.get("speed", "standard")), "difficulty": str(setup.get("difficulty", "prince"))}
	w.setup(data, m, civs, humans, seed_)
	w.ai = AIPlayer.new()
	return w


func _show_game() -> void:
	var game := GameScreen.new()
	game.app = self
	game.world = world
	game.ui_theme = ui_theme
	_set_screen(game)


func save_game(path: String) -> Error:
	if world == null:
		return ERR_UNAVAILABLE
	return world.save_to_file(path)


func load_game(path: String) -> bool:
	_end_net()
	var w: World = World.load_from_file(Data.data, path)
	if w == null:
		return false
	world = w
	world.ai = AIPlayer.new()
	_show_game()
	return true


func list_saves() -> Array[String]:
	var out: Array[String] = []
	for f: String in DirAccess.get_files_at(SAVE_DIR):
		if f.ends_with(".json"):
			out.append(SAVE_DIR.path_join(f))
	out.sort_custom(func(a: String, b: String) -> bool: return FileAccess.get_modified_time(a) > FileAccess.get_modified_time(b))
	return out
