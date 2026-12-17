class_name SmokeTour
extends Node
## Developer tour started with `-- --smoke=<dir>`: starts a game, opens every
## screen and saves screenshots to <dir>. Used to check the UI end to end.

var app: Node
var out_dir: String = ""
var extra_turns: int = 0
## Map to tour instead of a small generated one, e.g. "scenario:earth/medium.json" (--smoke-map=).
var map_ref: String = ""


func run() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	await _frames(10)
	await _shot("01_menu")
	# Settings dialog, one shot per tab.
	var menu: MainMenu = (app.get("_screen") as CanvasLayer).get_child(0) as MainMenu
	var settings: SettingsScreen = menu.open_settings()
	for tab: int in SettingsScreen.TABS.size():
		settings._tabs.current_tab = tab
		await _frames(4)
		await _shot("01s_settings_%d" % tab)
	settings.close()
	await _frames(2)
	# The AI friend (MCP) screen, one shot per AI.
	var ai: AiFriendScreen = AiFriendScreen.open(menu, app)
	for who: String in AiFriendScreen.AIS:
		ai._pick(who)
		await _frames(4)
		await _shot("01m_ai_friend_%s" % who)
	ai._close()
	await _frames(2)
	app.call("show_new_game")
	await _frames(5)
	var ng: NewGameScreen = (app.get("_screen") as CanvasLayer).get_child(0) as NewGameScreen
	var earth: int = ng._map_refs.find("earth")
	if earth >= 0:
		ng.select_map(earth)
		print("new game: %s -> %s" % [ng._size.get_item_text(ng._size.selected), ng._selected_map()])
	var waited: int = Time.get_ticks_msec()
	while not ng.previews_ready() and Time.get_ticks_msec() - waited < 30000:
		await _frames(1)
	print("new game: map pictures drawn in %d ms" % (Time.get_ticks_msec() - waited))
	await _frames(5)
	await _shot("01b_new_game")
	ng.show_step(1)
	ng.select_civ("romans")
	await _frames(8)
	await _shot("01c_new_game_civ")
	app.call("start_new_game", {"map": map_ref if not map_ref.is_empty() else "generator:continents", "size": Vector2i(60, 40),
		"seed": 11, "civ": "romans", "rivals": 3})
	await _frames(20)
	var game: GameScreen = app.get("_screen") as GameScreen
	await _shot("02_game_start")
	# Found a city with the first settler, then look at the city screen.
	for u: Unit in game.world.units_of(game.human):
		if game.world.can_found_city(u):
			game.select_unit(u.id)
			game._act("found")
			break
	await _frames(10)
	await _shot("03_city_screen")
	game.close_dialogs()
	game.open_tree("techs")
	await _frames(10)
	await _shot("04_techs")
	game.open_tree("civics")
	await _frames(10)
	await _shot("05_civics")
	Dialogs.discovery(game, "techs", "bronze_working")
	await _frames(5)
	await _shot("05b_discovery")
	Dialogs.era_screen(game, "medieval")
	await _frames(40)
	await _shot("05c_era")
	Dialogs.government(game)
	await _frames(5)
	await _shot("06_government")
	Dialogs.religion(game)
	await _frames(5)
	await _shot("07_religion")
	game.close_dialogs()
	# Play some turns with the AI moving the human too.
	var helper := AIPlayer.new()
	for i: int in 40:
		helper.play_turn(game.world, game.world.player(game.human))
		game.world.end_turn()
		await _frames(1)
	game.world.player(game.human).visibility.fill(Player.VIS_EXPLORED)
	game.world.update_visibility(game.human)
	game._dirty = true
	await _frames(10)
	var cities: Array[City] = game.world.cities_of(game.human)
	if not cities.is_empty():
		game.camera.center_on_cell(cities[0].cell)
	game.camera.set_pixel_zoom(3.0)
	await _frames(10)
	await _shot("08_after_40_turns")
	await _mode_shots(game, "08")
	if not cities.is_empty():
		await _road_demo(game, cities[0])
		await _volcano_demo(game, cities[0])
		await _wonder_demo(game, cities[0])
		await _watch_demo(game, cities[0])
		await _unit_owner_demo(game, cities[0])
	if not cities.is_empty():
		game.open_city(cities[0].id)
		await _frames(10)
		await _shot("09_city_later")
		game.close_dialogs()
	for o: Player in game.world.players:
		if o.id != game.human and not o.barbarian:
			game.world.meet(game.human, o.id)
	Dialogs.diplomacy(game)
	await _frames(5)
	await _shot("10_diplomacy")
	var rival: int = 1 if game.human == 0 else 0
	game.world.player(game.human).gold = 300
	Dialogs.deal(game, rival, [{"kind": "gold", "amount": 100}], [{"kind": "open_borders"}])
	await _frames(5)
	await _shot("10b_deal")
	Dialogs.great_people(game)
	await _frames(5)
	await _shot("10c_great_people")
	Dialogs.trade(game)
	await _frames(5)
	await _shot("10d_trade")
	if not cities.is_empty():
		await _pipeline_demo(game, cities[0], rival)
	if not cities.is_empty():
		await _chips_demo(game, cities[0])
	if not cities.is_empty():
		await _faith_policy_demo(game, cities[0])
		await _mega_demo(game, cities[0])
	game.world.congress = {"founded": 1, "dvp": {"0": 3, "1": 2}, "active": [{"id": "world_games", "until": game.world.turn + 12}],
		"session": {"items": ["ban_nukes", "climate_accord"], "ballots": {}, "opened": game.world.turn}}
	Dialogs.congress(game)
	await _frames(5)
	await _shot("10e_congress")
	game.world.congress = {}
	game.close_dialogs()
	for page: Array in [["natural_wonders", "everest"], ["units", "legion"], ["techs", "bronze_working"], ["buildings", "pyramids"],
			["districts", "industrial"], ["resources", "iron"], ["civilizations", "romans"], ["concepts", "support"]]:
		Dialogs.civilopedia(game, page[0], page[1])
		await _frames(5)
		await _shot("10f_infopedia_%s" % page[1])
		game.close_dialogs()
	var pedia_screen: InfopediaScreen = game.dialogs.get_node_or_null("Infopedia") as InfopediaScreen
	if pedia_screen == null:
		game.open_pedia()
		pedia_screen = game.dialogs.get_node("Infopedia") as InfopediaScreen
	pedia_screen._search.text = "пирам"
	pedia_screen._fill_list()
	await _frames(5)
	await _shot("10f_infopedia_search")
	game.close_dialogs()
	game.close_dialogs()
	game.camera.set_pixel_zoom(1.0)
	await _frames(10)
	await _shot("11_zoomed_out")
	# Frame time while panning across the whole map at this zoom.
	var t0: int = Time.get_ticks_usec()
	game.renderer.prof_chunk_us = 0
	game.renderer.prof_main_us = 0
	game.renderer.prof_chunks = 0
	var frames := 0
	var start: Vector2 = game.camera.position
	while Time.get_ticks_usec() - t0 < 3000000:
		game.camera.position = start + Vector2(float(frames) * 9.0, 0.0)
		await get_tree().process_frame
		frames += 1
	game.camera.position = start
	print("fps while panning zoomed out: %.1f (main draw %d ms, %d chunks %d ms)" % [float(frames) / (float(Time.get_ticks_usec() - t0) / 1000000.0),
		game.renderer.prof_main_us / 1000, game.renderer.prof_chunks, game.renderer.prof_chunk_us / 1000])
	# Long run: keep playing to shake out late-game errors, then show the end screen.
	for i2: int in extra_turns:
		if game.world.game_over:
			break
		helper.play_turn(game.world, game.world.player(game.human))
		game.world.end_turn()
		if i2 % 10 == 0:
			await _frames(1)
	if extra_turns > 0:
		game.world.player(game.human).visibility.fill(Player.VIS_EXPLORED)
		game.world.update_visibility(game.human)
		game.camera.set_pixel_zoom(2.0)
		var later: Array[City] = game.world.cities_of(game.human)
		if not later.is_empty():
			game.camera.center_on_cell(later[0].cell)
		await _mode_shots(game, "11b_late")
	print("turn %d, cities %d, techs %d" % [game.world.turn, game.world.cities_of(game.human).size(), game.world.player(game.human).techs.size()])
	var save_path: String = out_dir.path_join("smoke_save.json")
	game.world.save_to_file(save_path)
	app.call("load_game", save_path)
	await _frames(10)
	game = app.get("_screen") as GameScreen
	await _shot("12_loaded_save")
	if not game.world.game_over:
		game.world._win(game.human, "science")
	await _frames(10)
	await _shot("13_end_screen")
	print("smoke tour done")
	get_tree().quit(0)


## One screenshot per map display mode, then back to the plain map.
func _mode_shots(game: GameScreen, prefix: String) -> void:
	for mode: String in MapOverlay.MODES:
		if mode.is_empty():
			continue
		game.set_map_mode(mode)
		await _frames(5)
		await _shot("%s_mode_%s" % [prefix, mode])
		if mode == "climate":
			for view: String in MapOverlay.CLIMATE_VIEWS:
				if view != "temperature":
					game.set_climate_view(view)
					await _frames(5)
					await _shot("%s_mode_climate_%s" % [prefix, view])
			game.set_climate_view("temperature")
	game.set_map_mode("")


func _frames(n: int) -> void:
	for i: int in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name + ".png"))
	print("saved ", name)


## Raises a volcano three tiles from a city, lets it erupt and shows the lava
## and the ash cloud, then the lava field a few turns later.
func _volcano_demo(game: GameScreen, c: City) -> void:
	var w: World = game.world
	var v := Vector2i(-1, -1)
	for cell: Vector2i in w.map.cells_in_radius(c.cell, 3):
		if w.map.distance(cell, c.cell) == 3 and w.is_land(cell) and w.city_at(cell) == null and w.district_id_at(cell).is_empty():
			v = cell
			break
	if v.x < 0:
		return
	LivingMap.change_terrain(w, v, "volcano")
	w.map.volcanoes[v] = {"freq": 0.0, "power": 3}
	w.rumble[v] = 1
	w.map.touch(v)
	game.camera.center_on_cell(v)
	game.camera.set_pixel_zoom(3.0)
	game._dirty = true
	game.renderer.refresh_state()
	await _frames(8)
	await _shot("08v_volcano_rumbling")
	Volcanoes.erupt(w, v, true)
	game.renderer.refresh_state()
	await _frames(8)
	await _shot("08v_volcano_erupted")
	game.set_map_mode("climate")
	game.set_climate_view("fertility")
	await _frames(5)
	await _shot("08v_volcano_fertility")
	game.set_climate_view("temperature")
	game.set_map_mode("")


## Builds a wonder on its own tile next to a city and shows a natural wonder.
func _wonder_demo(game: GameScreen, c: City) -> void:
	var w: World = game.world
	w.player(c.owner).techs["masonry"] = true
	var sites: Array[Vector2i] = w.wonder_sites(c, "pyramids")
	if not sites.is_empty() and w.set_production(c.id, "building", "pyramids", sites[0]):
		c.shields = 100000
		w._produce(c, {"shield_surplus": 0}, [])
		game.renderer.refresh_state()
		game.camera.center_on_cell(sites[0])
		game.camera.set_pixel_zoom(3.0)
		await _frames(8)
		await _shot("08w_wonder_tile")
		game.open_city(c.id)
		await _frames(10)
		await _shot("08w_wonder_city")
		game.close_dialogs()
	if not w.map.natural_wonders.is_empty():
		var nc: Vector2i = w.map.natural_wonders.keys()[0]
		game.camera.center_on_cell(nc)
		game.select_cell(nc) if game.has_method("select_cell") else null
		await _frames(8)
		await _shot("08n_natural_wonder")


## Lays every road type around a city (a ring and spokes) and takes a close-up.
## Signal fires and watchtowers on fields around the city; enemies to the
## east light the chain (08x_watch), then the watchtower article.
func _watch_demo(game: GameScreen, c: City) -> void:
	var w: World = game.world
	var m: HexMap = w.map
	var spots: Array[Vector2i] = []
	for cell: Vector2i in m.cells_in_radius(c.cell, 3):
		if m.distance(cell, c.cell) >= 2 and w.is_land(cell) and w.city_at(cell) == null and w.district_id_at(cell).is_empty():
			spots.append(cell)
	var kinds: Array[String] = ["watchtower", "signal_fire", "watchtower", "signal_fire"]
	var fields: Array[String] = ["farm", "farm", "mine", ""]
	for i: int in mini(4, spots.size()):
		var at: Vector2i = spots[i * spots.size() / 4]
		if not fields[i].is_empty():
			m.set_improvement(at, "land", fields[i])
		m.set_improvement(at, "road", "road")
		m.set_improvement(at, WatchPosts.LAYER, kinds[i])
		w.watch.get_or_add("owner", {})[at] = c.owner
	var foe: int = -1
	for o: Player in w.players:
		if o.id != c.owner and o.alive and not o.barbarian:
			foe = o.id
			break
	var near := Vector2i(-1, -1)
	for cell2: Vector2i in m.cells_in_radius(spots[0], 2):
		if w.is_land(cell2) and w.owner_at(cell2) != c.owner and w.units_at(cell2).is_empty() and w.city_at(cell2) == null:
			near = cell2
	if foe >= 0 and near.x >= 0:
		w.player(c.owner).at_war[foe] = w.turn
		w.player(foe).at_war[c.owner] = w.turn
		w.create_unit("warriors", foe, near)
	WatchPosts.update(w, c.owner)
	w.update_visibility(c.owner)
	print("watch posts lit: %d, city warned: %s" % [(w.watch.get("lit", {}) as Dictionary).size(), WatchPosts.is_alerted(w, c)])
	game.camera.center_on_cell(c.cell)
	game.camera.set_pixel_zoom(4.0)
	game._dirty = true
	await _frames(10)
	await _shot("08x_watch")
	game.open_pedia("improvements", "watchtower")
	await _frames(10)
	await _shot("08x_pedia_watchtower")
	game.close_dialogs()


## A foreign unit next to our city: the mouse over it shows whose it is
## (08u_unit_owner); then a deal offer with "No for 10 turns" (10n_deal_offer).
func _unit_owner_demo(game: GameScreen, c: City) -> void:
	var w: World = game.world
	var other: int = -1
	for o: Player in w.players:
		if o.id != c.owner and o.alive and not o.barbarian:
			other = o.id
			break
	if other < 0:
		return
	var at := Vector2i(-1, -1)
	for cell: Vector2i in w.map.neighbors(c.cell):
		if w.is_land(cell) and w.units_at(cell).is_empty() and w.city_at(cell) == null:
			at = cell
			break
	if at.x < 0:
		return
	w.meet(c.owner, other)
	w.create_unit("warriors", other, at)
	w.create_unit("warriors", other, at)
	w.create_unit("settlers", other, at)
	w.update_visibility(c.owner)
	game.camera.center_on_cell(c.cell)
	game.camera.set_pixel_zoom(4.0)
	game._dirty = true
	await _frames(5)
	var screen: Vector2 = game.renderer.get_global_transform_with_canvas() * game.renderer.cell_center(at)
	game.get_viewport().warp_mouse(screen)
	var ev := InputEventMouseMotion.new()
	ev.position = screen
	ev.global_position = screen
	Input.parse_input_event(ev)
	await _frames(6)
	await _shot("08u_unit_owner")
	game._unit_tip.visible = false
	Diplomacy.offer_to_human(w, other, c.owner, [{"kind": "gold", "amount": 50}], [{"kind": "open_borders"}])
	Dialogs.deal_offer(game, w.deal_offers.size() - 1)
	await _frames(5)
	await _shot("10n_deal_offer")
	game.close_dialogs()
	w.deal_offers.clear()


func _road_demo(game: GameScreen, c: City) -> void:
	var m: HexMap = game.world.map
	var types: Array[String] = ["road", "road_stone", "road_asphalt", "railroad"]
	var ring: Array[Vector2i] = []
	for cell: Vector2i in m.cells_in_radius(c.cell, 3):
		if m.distance(cell, c.cell) == 3 or (cell.y == c.cell.y and cell != c.cell):
			ring.append(cell)
	for i: int in ring.size():
		if game.world.is_land(ring[i]):
			m.set_improvement(ring[i], "road", types[(ring[i].x + ring[i].y * 3) % 4 if m.distance(ring[i], c.cell) == 3 else i % 4])
	# A winding river below the city with a bridge of each type where roads cross it.
	var path: Array = []
	var bridges: Array[String] = ["bridge_wood", "bridge_stone", "bridge_steel"]
	for i2: int in 9:
		var cell := Vector2i(c.cell.x - 4 + i2, c.cell.y + 2)
		if game.world.is_land(cell):
			path.append([cell.x, cell.y])
		elif not path.is_empty():
			break
	m.add_river(path)
	var k := 0
	for pt: Array in path:
		var rc := Vector2i(int(pt[0]), int(pt[1]))
		if not m.improvement_at(rc, "road").is_empty():
			m.set_improvement(rc, "bridge", bridges[k % 3])
			k += 1
	game.camera.center_on_cell(c.cell + Vector2i(0, 1))
	game.camera.set_pixel_zoom(4.0)
	game._dirty = true
	await _frames(10)
	await _shot("08r_roads")
	# A revolt: low support, a disloyal tile, bandits; shown in the support mode.
	c.support = 10
	for cell2: Vector2i in game.world.tile_loyalty.keys():
		game.world.tile_loyalty[cell2] = 5
	var rules: Dictionary = game.world.data.config("rules")["revolts"]
	var old_pct: Variant = rules["peace_pct"]
	rules["peace_pct"] = 100
	Revolts.update_all(game.world)
	rules["peace_pct"] = old_pct
	game.set_map_mode("support")
	game._dirty = true
	await _frames(10)
	await _shot("08s_revolt")
	game.set_map_mode("")
	game.camera.set_pixel_zoom(3.0)


## Oil and gas pipes from two deposits to a city, a tanker contract with a rival
## through oil terminals, the energy screen and a price offer from the rival.
func _pipeline_demo(game: GameScreen, c: City, rival: int) -> void:
	var w: World = game.world
	game.close_dialogs()
	var m: HexMap = w.map
	var placed := 0
	for cell: Vector2i in m.cells_in_radius(c.cell, 2):
		if m.distance(cell, c.cell) != 2 or not w.is_land(cell) or not w.district_id_at(cell).is_empty() or placed >= 2:
			continue
		var kind: String = Pipelines.KINDS[placed]
		w.tile_owner[m.index_of(cell)] = c.owner
		m.set_resource(cell, Pipelines.resource_of(w, kind))
		m.deposits[cell] = {"depth": 0, "amount": -1}
		w.player(c.owner).discovered[cell] = true
		w.player(c.owner).techs[str(w.data.find("resources", m.resource_at(cell)).get("requires_tech", ""))] = true
		m.set_improvement(cell, Pipelines.layer_of(kind), kind + "_pipeline")
		for n: Vector2i in m.neighbors(cell):
			if m.distance(n, c.cell) == 1 and w.is_land(n) and w.district_id_at(n).is_empty():
				m.set_improvement(n, Pipelines.layer_of(kind), kind + "_pipeline")
				break
		placed += 1
	# A solar plant on a field next to the city, a nuclear station three tiles
	# out and a power line to the city.
	var east := Vector2i(c.cell.x + 1, c.cell.y)
	if w.is_land(east) and w.district_id_at(east).is_empty():
		m.set_improvement(east, "power", "solar_plant")
	var line: Array[Vector2i] = []
	for dx: int in range(1, 5):
		var lc := Vector2i(c.cell.x - dx, c.cell.y)
		if not w.is_land(lc) or not w.district_id_at(lc).is_empty():
			break
		line.append(lc)
	if line.size() == 4:
		var station: Vector2i = line.pop_back()
		m.set_improvement(station, "land", "nuclear_station")
		w.plant_owner[station] = c.owner
		for lc2: Vector2i in line:
			m.set_improvement(lc2, "power_line", "power_line")
	w.pipe_version += 1
	var theirs: Array[City] = w.cities_of(rival)
	if not theirs.is_empty():
		c.buildings.append("oil_terminal")
		theirs[0].buildings.append("oil_terminal")
		w.pipe_version += 1
		Pipelines._apply(w, {"type": "new", "from": game.human, "to": rival, "res": "oil", "seller": game.human, "buyer": rival, "units": 1, "price": 6})
	game.camera.center_on_cell(c.cell)
	game.camera.set_pixel_zoom(4.0)
	game._dirty = true
	await _frames(10)
	await _shot("10g_pipelines")
	EnergyScreen.open(game)
	await _frames(5)
	await _shot("10h_energy")
	if not w.supply_deals.is_empty():
		w.supply_offers.append({"type": "price", "from": rival, "to": game.human, "deal": int(w.supply_deals[0]["id"]), "price": 4})
		EnergyScreen.offer(game, w.supply_offers.size() - 1)
		await _frames(5)
		await _shot("10i_supply_offer")
		w.supply_offers.clear()
	game.close_dialogs()
	game.camera.set_pixel_zoom(3.0)


## Quartz -> silicon wafers -> microchips: the build list offers the fab, the
## city shows what its plants make, the trade screen how much the civilization makes.
func _chips_demo(game: GameScreen, c: City) -> void:
	var w: World = game.world
	game.close_dialogs()
	var p: Player = w.player(c.owner)
	for t: String in ["electricity", "industrialization", "semiconductors", "integrated_circuits"]:
		p.techs[t] = true
	if not c.has_district("industrial"):
		var sites: Array[Vector2i] = w.district_sites(c, "industrial")
		if sites.is_empty():
			return
		c.districts[sites[0]] = "industrial"
	for cell: Vector2i in w.map.cells_in_radius(c.cell, 2):
		if cell != c.cell and w.owner_at(cell) == c.owner and w.map.resource_at(cell).is_empty() and w.district_id_at(cell).is_empty() and w.is_land(cell):
			w.map.set_resource(cell, "quartz")
			w.map.deposits[cell] = {"depth": 0, "amount": -1}
			p.discovered[cell] = true
			break
	for b: String in ["workshop", "factory", "wafer_plant"]:
		if not c.has_building(b):
			c.buildings.append(b)
	game.open_city(c.id)
	await _frames(10)
	await _shot("10j_chips_build_list")
	game.close_dialogs()
	c.buildings.append("chip_fab")
	game.open_city(c.id)
	await _frames(10)
	await _shot("10j_chips_city")
	game.close_dialogs()
	Dialogs.trade(game)
	await _frames(5)
	await _shot("10j_chips_trade")
	game.close_dialogs()
	for page: Array in [["resources", "microchips"], ["buildings", "chip_fab"], ["concepts", "microchips"]]:
		Dialogs.civilopedia(game, page[0], page[1])
		await _frames(5)
		await _shot("10j_pedia_%s_%s" % page)
		game.close_dialogs()


## Dogma slots and religious units, policy cards and taxation, a deep quarry and
## an airport: the religion and government windows, a missionary's actions and
## the new Infopedia pages.
func _faith_policy_demo(game: GameScreen, c: City) -> void:
	var w: World = game.world
	game.close_dialogs()
	var p: Player = w.player(c.owner)
	for t: String in ["mysticism", "monotheism", "philosophy", "geology", "mining", "flight"]:
		p.techs[t] = true
	if p.religion.is_empty():
		if not c.has_district(w.holy_site_district()):
			var sites: Array[Vector2i] = w.district_sites(c, w.holy_site_district())
			if not sites.is_empty():
				c.districts[sites[0]] = w.holy_site_district()
				w._district_cells[sites[0]] = c.id
		p.faith = maxi(p.faith, 100)
		var fb: Array[String] = w.free_beliefs("founder")
		var wb: Array[String] = w.free_beliefs("follower")
		if not fb.is_empty() and not wb.is_empty():
			w.found_religion(p.id, fb[0], wb[0], true)
	if not p.religion.is_empty():
		p.faith = 900
		w.religions[p.religion]["slots"] = maxi(Religion.open_slots(w, p.religion), 3)
		var kind: String = Religion.pending_kind(w, p.religion)
		if not kind.is_empty() and not w.free_beliefs(kind).is_empty():
			Religion.adopt(w, p.id, w.free_beliefs(kind)[0])
		Dialogs.religion(game)
		await _frames(5)
		await _shot("10k_religion_dogmas")
		game.close_dialogs()
		var m: Unit = Religion.buy(w, c.id, "missionary")
		if m != null:
			game.selected = m.id
			game._dirty = true
			await _frames(5)
			await _shot("10k_missionary")
	for civic: String in ["craftsmanship", "military_tradition", "oral_tradition", "early_empire", "drama_and_poetry", "political_philosophy"]:
		p.civics[civic] = true
	p.government = "monarchy"
	p.policy_free = true
	Policies.ai_fill(w, p.id)
	p.tax_level = "high"
	Dialogs.government(game)
	await _frames(5)
	await _shot("10k_government_policies")
	p.state_policy = {"propaganda": 3, "religion": 2, "repression": 3, "monopolies": 2, "militarization": 2, "education": 3}
	Dialogs.state_policy(game)
	await _frames(5)
	await _shot("10l_state_policy")
	game.close_dialogs()
	# A geologist on automatic survey and a deep deposit with a quarry.
	var g: Unit = w.create_unit("geologist", p.id, c.cell)
	game.selected = g.id
	game._dirty = true
	await _frames(5)
	await _shot("10k_geologist")
	for cell: Vector2i in w.map.cells_in_radius(c.cell, 2):
		if cell != c.cell and w.owner_at(cell) == c.owner and w.district_id_at(cell).is_empty() and w.is_land(cell) and w.map.resource_at(cell).is_empty():
			w.map.set_terrain(cell, "hills")
			w.map.set_resource(cell, "diamonds")
			w.map.deposits[cell] = {"depth": 2, "amount": 100}
			p.discovered[cell] = true
			w.map.set_improvement(cell, "land", "deep_quarry")
			w.map.touch(cell)
			break
	c.buildings.append("airport")
	game.camera.center_on_cell(c.cell)
	game._dirty = true
	await _frames(10)
	await _shot("10k_quarry_map")
	for page: Array in [["units", "missionary"], ["beliefs", "pagoda"], ["civics", "political_philosophy"], ["governments", "democracy"],
			["improvements", "deep_quarry"], ["resources", "lithium"], ["buildings", "airport"], ["concepts", "dogmas"], ["concepts", "policies"]]:
		Dialogs.civilopedia(game, page[0], page[1])
		await _frames(5)
		await _shot("10k_pedia_%s_%s" % page)
		game.close_dialogs()


## Megaprojects and demolishing, a geologist surveying very deep, the new
## techs (history, scientific theory, vulcanization, archaeology) in the Infopedia.
func _mega_demo(game: GameScreen, c: City) -> void:
	var w: World = game.world
	game.close_dialogs()
	var p: Player = w.player(c.owner)
	for t: String in ["history", "scientific_theory", "archaeology", "economics", "steel", "electricity", "mass_production",
			"geology", "seismology", "vulcanization", "plastics", "printing_press"]:
		p.techs[t] = true
	if not c.has_district("theater"):
		var sites: Array[Vector2i] = w.district_sites(c, "theater")
		if not sites.is_empty():
			c.districts[sites[0]] = "theater"
			w._district_cells[sites[0]] = c.id
	for b: String in ["amphitheater", "museum"]:
		if not c.has_building(b):
			c.buildings.append(b)
	p.gold = maxi(p.gold, 500)
	w.set_production(c.id, "building", "triumphal_arch")
	game.open_city(c.id)
	await _frames(10)
	await _shot("10m_mega_build_list")
	game.close_dialogs()
	for b2: String in ["palace_of_the_people", "archaeological_museum"]:
		if not c.has_building(b2):
			c.buildings.append(b2)
	game.open_city(c.id)
	await _frames(10)
	var cs: CityScreen = game.dialogs.get_child(game.dialogs.get_child_count() - 1) as CityScreen
	if cs != null:
		cs._confirm_demolish("palace_of_the_people")
		await _frames(5)
		await _shot("10m_mega_demolish")
	game.close_dialogs()
	var g: Unit = w.create_unit("geologist", p.id, c.cell)
	w.cmd.automate(g.id, Automation.SURVEY)
	for i: int in 3:
		Automation.run(w, p.id)
		for u: Unit in w.units_of(p.id):
			u.moves_left = w.full_moves(u)
			u.done = false
	game.selected = g.id
	game.camera.center_on_cell(g.cell)
	game.set_map_mode("resources")
	game._dirty = true
	await _frames(10)
	await _shot("10m_geologist_survey")
	game.set_map_mode("")
	for page: Array in [["buildings", "palace_of_the_people"], ["units", "geologist"], ["techs", "archaeology"],
			["buildings", "archaeological_museum"], ["resources", "plastics"], ["techs", "vulcanization"]]:
		Dialogs.civilopedia(game, page[0], page[1])
		await _frames(5)
		await _shot("10m_pedia_%s_%s" % page)
		game.close_dialogs()
